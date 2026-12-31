// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// XEP-0277 microblog service for one XMPP account: fetches and caches the
// account's own feed and followed contacts' feeds, publishes/edits/retracts
// posts, and reads/writes comments and likes on post comments nodes.

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:mime/mime.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/persistence/account/xmpp/blog_cache.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class XmppBlog {
  XmppBlog(this.session) {
    _subs.add(session.xmpp.pubsubNotifications.listen(_onNotification));
    _subs.add(session.xmpp.pubsubAnnouncements.listen(_onAnnouncement));
    _subs.add(session.xmpp.pubsubRetracts.listen(_onRetract));
  }

  final XmppSession session;
  final _log = Logger('XmppBlog');
  final _storeLock = Lock();
  final _subs = <StreamSubscription<Object?>>[];
  final _ensuredCommentsNodes = <String>{};

  final _commentChanges = StreamController<BlogCommentTarget>.broadcast();

  /// Emits the comments node name whenever a comment or like is published or
  /// retracted on that node, so an expanded post can reload its discussion.
  Stream<BlogCommentTarget> get commentChanges => _commentChanges.stream;

  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _commentChanges.close();
  }

  String get _ownBare {
    return JID.fromString(session.account.userId).toBare().toString();
  }

  String _ownKey() => normalizeBlogJid(_ownBare) ?? _ownBare.toLowerCase();

  String? _ownerOf(String raw) {
    try {
      final jid = JID.fromString(raw.trim()).toBare();
      if (jid.domain.isEmpty) return null;
      return jid.toString();
    } catch (_) {
      return null;
    }
  }

  Stream<List<BlogPost>> watchPosts() => session.db.metadataDao
      .watchMetaValue(blogPostsMetaKey)
      .map(decodeBlogPosts);

  Stream<Set<String>> watchFollowing() => session.db.metadataDao
      .watchMetaValue(blogFollowsMetaKey)
      .map(decodeBlogFollows);

  Future<Set<String>> following() async => decodeBlogFollows(
    await session.db.metadataDao.metaValue(blogFollowsMetaKey),
  );

  bool get _connected =>
      session.xmpp.state == ConnectionStatus.connected &&
      session.xmpp.pubsub != null;

  // -------------------------------------------------------------------------
  // Cache
  // -------------------------------------------------------------------------

  Future<List<BlogPost>> _readPosts() async => [
    ...decodeBlogPosts(
      await session.db.metadataDao.metaValue(blogPostsMetaKey),
    ),
  ];

  Future<void> _writePosts(List<BlogPost> posts) => session.db.metadataDao
      .setMetaValue(blogPostsMetaKey, encodeBlogPosts(posts));

  Future<void> _upsertPost(BlogPost post) => _storeLock.synchronized(() async {
    final posts = await _readPosts();
    posts.removeWhere((p) => p.sameIdentity(post.author, post.id));
    posts.add(post);
    await _writePosts(posts);
  });

  Future<void> _removePost(String author, String id) =>
      _storeLock.synchronized(() async {
        final posts = await _readPosts();
        final before = posts.length;
        posts.removeWhere((p) => p.sameIdentity(author, id));
        if (posts.length != before) await _writePosts(posts);
      });

  Future<void> _removeAuthorPosts(String author) => _storeLock.synchronized(
    () async {
      final posts = await _readPosts();
      final before = posts.length;
      posts.removeWhere((p) => p.author.toLowerCase() == author.toLowerCase());
      if (posts.length != before) await _writePosts(posts);
    },
  );

  Future<void> _saveFollows(Set<String> follows) => session.db.metadataDao
      .setMetaValue(blogFollowsMetaKey, encodeBlogFollows(follows));

  // -------------------------------------------------------------------------
  // Inbound notifications
  // -------------------------------------------------------------------------

  void _onNotification(PubSubNotificationEvent event) {
    final owner = _ownerOf(event.from);
    if (owner == null) return;
    final node = event.item.node;
    if (node == microblogNode) {
      final parsed = parseMicroblogPost(
        event.item.payload,
        itemId: event.item.id,
        publisher: owner,
      );
      if (parsed != null) {
        unawaited(_upsertPost(_toDomain(parsed)));
      }
    } else if (node.startsWith(microblogCommentsNodePrefix)) {
      _notifyCommentChange(owner, node);
    }
  }

  Future<void> _onAnnouncement(PubSubAnnouncementEvent event) async {
    final owner = _ownerOf(event.from);
    if (owner == null) return;
    final node = event.node;
    if (node != microblogNode &&
        !node.startsWith(microblogCommentsNodePrefix)) {
      return;
    }
    final pm = session.xmpp.pubsub;
    if (pm == null) return;
    try {
      final result = await pm.getItem(JID.fromString(owner), node, event.id);
      if (result.isType<PubSubError>()) return;
      final item = result.get<PubSubItem>();
      if (node == microblogNode) {
        final parsed = parseMicroblogPost(
          item.payload,
          itemId: item.id,
          publisher: owner,
        );
        if (parsed != null) await _upsertPost(_toDomain(parsed));
      } else {
        _notifyCommentChange(owner, node);
      }
    } catch (e) {
      _log.fine('could not fetch announced blog item: $e');
    }
  }

  void _onRetract(PubSubRetractEvent event) {
    final owner = _ownerOf(event.from);
    if (owner == null) return;
    if (event.node == microblogNode) {
      unawaited(_removePost(owner, event.id));
    } else if (event.node.startsWith(microblogCommentsNodePrefix)) {
      _notifyCommentChange(owner, event.node);
    }
  }

  void _notifyCommentChange(String owner, String node) {
    if (!_commentChanges.isClosed) {
      _commentChanges.add((jid: owner.toLowerCase(), node: node));
    }
  }

  // -------------------------------------------------------------------------
  // Feed refresh
  // -------------------------------------------------------------------------

  /// Fetches the account's own microblog and every followed contact's blog.
  /// Returns the number of posts parsed from the server.
  Future<int> refresh() async {
    if (!_connected) return 0;
    final pm = session.xmpp.pubsub!;
    final sources = <String, String>{
      _ownKey(): _ownBare,
      for (final key in await following()) key: key,
    };
    var fetched = 0;
    for (final entry in sources.entries) {
      if (!_connected) break;
      final source = entry.value;
      final jid = JID.fromString(source).toBare();
      try {
        final result = await pm.getItems(jid, microblogNode);
        if (result.isType<PubSubError>()) {
          final error = result.get<PubSubError>();
          if (pubSubErrorMeansAbsent(error)) {
            await _removeAuthorPosts(jid.toString());
          }
          continue;
        }
        final items = result.get<List<PubSubItem>>();
        final listed = <String>{};
        final posts = <BlogPost>[];
        for (final item in items) {
          final parsed = parseMicroblogPost(
            item.payload,
            itemId: item.id,
            publisher: jid.toString(),
            fallbackTime: DateTime.now(),
          );
          if (parsed == null) continue;
          listed.add(parsed.id);
          posts.add(_toDomain(parsed));
          fetched++;
        }
        for (final post in posts) {
          await _upsertPost(post);
        }
        await _pruneMissing(pm, jid, listed);
      } catch (e) {
        _log.fine('blog fetch failed for $source: $e');
      }
    }
    return fetched;
  }

  /// Confirms individually that cached posts of [author] no longer on the
  /// server are really gone before dropping them.
  Future<void> _pruneMissing(
    PubSubManager pm,
    JID author,
    Set<String> listed,
  ) async {
    final key = normalizeBlogJid(author.toString());
    if (key == null) return;
    final cached = await _readPosts();
    final missing = [
      for (final post in cached)
        if (normalizeBlogJid(post.author) == key && !listed.contains(post.id))
          post.id,
    ];
    var checked = 0;
    for (final id in missing) {
      if (++checked > 50 || !_connected) break;
      try {
        final result = await pm.getItem(author, microblogNode, id);
        if (result.isType<PubSubError>()) {
          if (pubSubErrorMeansAbsent(result.get<PubSubError>())) {
            await _removePost(author.toString(), id);
          }
          continue;
        }
        final item = result.get<PubSubItem>();
        final parsed = parseMicroblogPost(
          item.payload,
          itemId: item.id,
          publisher: author.toString(),
          fallbackTime: DateTime.now(),
        );
        if (parsed != null) await _upsertPost(_toDomain(parsed));
      } catch (_) {
        // Keep the cached post on a transient failure.
      }
    }
  }

  // -------------------------------------------------------------------------
  // Follow / unfollow
  // -------------------------------------------------------------------------

  Future<bool> setFollowing(String contactJid, bool follow) async {
    final pm = session.xmpp.pubsub;
    final key = normalizeBlogJid(contactJid);
    if (pm == null || key == null || !_connected) return false;
    final JID jid;
    try {
      jid = JID.fromString(contactJid.trim()).toBare();
    } catch (_) {
      return false;
    }
    try {
      final result = follow
          ? await pm.subscribe(jid, microblogNode)
          : await pm.unsubscribe(jid, microblogNode);
      if (result.isType<PubSubError>()) return false;
      if (!result.isType<bool>() || !result.get<bool>()) return false;
      final follows = await following();
      final next = {...follows};
      if (follow) {
        next.add(key);
      } else {
        next.remove(key);
      }
      await _saveFollows(next);
      if (!follow) await _removeAuthorPosts(jid.toString());
      return true;
    } catch (e) {
      _log.fine('could not ${follow ? 'follow' : 'unfollow'} $contactJid: $e');
      return false;
    }
  }

  // -------------------------------------------------------------------------
  // Publishing
  // -------------------------------------------------------------------------

  Future<bool> _ensureNode(
    PubSubManager pm,
    JID owner,
    String node,
    XMLNode Function(String maxItems) buildConfig,
  ) async {
    try {
      final first = await pm.createNode(owner, node, buildConfig('max'));
      if (first.isType<bool>() && first.get<bool>()) return true;
      final retry = await pm.createNode(
        owner,
        node,
        buildConfig(microblogFallbackMaxItems),
      );
      return retry.isType<bool>() && retry.get<bool>();
    } catch (e) {
      _log.fine('could not create node $node: $e');
      return false;
    }
  }

  Future<({String model, List<String> groups})> _microblogAccess(
    PubSubManager pm,
    JID owner,
  ) async {
    const fallback = (model: 'presence', groups: <String>[]);
    try {
      final result = await pm.getNodeConfig(owner, microblogNode);
      if (result.isType<PubSubError>()) return fallback;
      final form = result.get<DataForm>();
      final rawModel = form
          .getFieldByVar('pubsub#access_model')
          ?.values
          .firstOrNull;
      final groups =
          form.getFieldByVar('pubsub#roster_groups_allowed')?.values ??
          const <String>[];
      final model = switch (rawModel) {
        'open' || 'presence' || 'whitelist' || 'authorize' => rawModel!,
        'roster' => groups.isEmpty ? 'presence' : 'roster',
        _ => 'presence',
      };
      return (
        model: model,
        groups: model == 'roster' ? List<String>.from(groups) : <String>[],
      );
    } catch (_) {
      return fallback;
    }
  }

  Future<bool> _createCommentsNode(
    PubSubManager pm,
    JID owner,
    String node,
    ({String model, List<String> groups}) access,
    String maxItems, {
    required bool includeItemPublisher,
  }) async {
    try {
      final result = await pm.createNode(
        owner,
        node,
        buildMicroblogCommentsNodeConfigXml(
          maxItems: maxItems,
          accessModel: access.model,
          rosterGroups: access.groups,
          includeItemPublisher: includeItemPublisher,
        ),
      );
      return result.isType<bool>() && result.get<bool>();
    } catch (_) {
      return false;
    }
  }

  Future<void> _ensureCommentsNode(
    PubSubManager pm,
    JID owner,
    String postId,
  ) async {
    final node = microblogCommentsNode(postId);
    if (_ensuredCommentsNodes.contains(node)) return;
    final access = await _microblogAccess(pm, owner);
    var exists = false;
    for (final (maxItems, stamp) in [
      ('max', true),
      (microblogFallbackMaxItems, true),
      ('max', false),
      (microblogFallbackMaxItems, false),
    ]) {
      exists = await _createCommentsNode(
        pm,
        owner,
        node,
        access,
        maxItems,
        includeItemPublisher: stamp,
      );
      if (exists) break;
    }
    if (!exists) return;
    // A node auto-created on publish (or created by an older client) may
    // carry the server's tiny default item cap or widen/narrow its audience.
    // Reconfigure the existing node to match the microblog and keep history.
    try {
      final configured = await pm.configure(
        owner,
        node,
        PubSubPublishOptions(accessModel: access.model, maxItems: 'max'),
      );
      if (configured.isType<PubSubError>()) {
        await pm.configure(
          owner,
          node,
          PubSubPublishOptions(
            accessModel: access.model,
            maxItems: microblogFallbackMaxItems,
          ),
        );
      }
    } catch (e) {
      _log.fine('could not align comments node config: $e');
    }
    _ensuredCommentsNodes.add(node);
  }

  /// Publishes a new post or replaces the existing post [existingId].
  /// Returns the stored post, or null when the server rejected it.
  Future<BlogPost?> publishPost({
    String? existingId,
    String title = '',
    String content = '',
    String? attachmentUrl,
    String? attachmentType,
    String? linkUrl,
    DateTime? published,
  }) async {
    final pm = session.xmpp.pubsub;
    if (!_connected || pm == null) return null;
    final owner = _ownBare;
    final ownerJid = JID.fromString(owner).toBare();
    final isEdit = existingId != null;
    final postId = existingId ?? newMicroblogItemId();
    final now = DateTime.now().toUtc();
    final publishedAt = published?.toUtc() ?? now;
    final displayName = session.account.displayName.trim().isEmpty
        ? null
        : session.account.displayName.trim();
    final entry = buildMicroblogEntry(
      postId: postId,
      ownerJid: owner,
      updated: now,
      published: publishedAt,
      displayName: displayName,
      title: title,
      content: content,
      attachmentUrl: attachmentUrl,
      attachmentType: attachmentType,
      linkUrl: linkUrl,
    );
    if (!isEdit) {
      await _ensureNode(
        pm,
        ownerJid,
        microblogNode,
        (maxItems) => buildMicroblogNodeConfigXml(maxItems: maxItems),
      );
    }
    try {
      final result = await pm.publish(
        ownerJid,
        microblogNode,
        entry,
        id: postId,
      );
      if (result.isType<PubSubError>()) return null;
      if (!result.isType<bool>() || !result.get<bool>()) {
        // The server may omit the echoed id on publish; result type alone is
        // not proof of failure when the IQ itself was a result.
      }
    } catch (e) {
      _log.warning('publishPost failed: $e');
      return null;
    }
    if (!isEdit) {
      await _ensureCommentsNode(pm, ownerJid, postId);
    }
    // Serialise and re-parse so namespace handling matches what the server
    // and other clients will see on the wire.
    final parsed = parseMicroblogPost(
      XMLNode.fromString(entry.toXml()),
      itemId: postId,
      publisher: owner,
      fallbackTime: now,
    );
    if (parsed != null) await _upsertPost(_toDomain(parsed));
    return parsed == null ? null : _toDomain(parsed);
  }

  /// Retracts one of our own posts.
  Future<bool> retractPost(BlogPost post) async {
    final pm = session.xmpp.pubsub;
    if (!_connected || pm == null) return false;
    final ownerKey = normalizeBlogJid(post.author);
    if (ownerKey == null || ownerKey != _ownKey()) return false;
    try {
      final result = await pm.retract(
        JID.fromString(_ownBare).toBare(),
        microblogNode,
        post.id,
        notify: true,
      );
      if (result.isType<PubSubError>()) return false;
      await _removePost(post.author, post.id);
      return true;
    } catch (e) {
      _log.warning('retractPost failed: $e');
      return false;
    }
  }

  /// Publishes a comment (or the `♥` like marker) on [post]'s comments node.
  Future<bool> publishComment(BlogPost post, String text) async {
    final pm = session.xmpp.pubsub;
    if (!_connected || pm == null) return false;
    final body = text.trim();
    if (body.isEmpty) return false;
    final target = parseMicroblogPubsubUri(post.commentsNodeUri);
    if (target == null) return false;
    final own = _ownBare;
    final commentId = newMicroblogItemId();
    final now = DateTime.now().toUtc();
    final displayName = session.account.displayName.trim().isEmpty
        ? null
        : session.account.displayName.trim();
    final entry = buildMicroblogCommentEntry(
      commentId: commentId,
      ownerJid: own,
      text: text,
      updated: now,
      displayName: displayName,
    );
    if (target.jid.toString().toLowerCase() == own.toLowerCase() &&
        target.node.startsWith(microblogCommentsNodePrefix)) {
      final postId = target.node.substring(microblogCommentsNodePrefix.length);
      if (postId.isNotEmpty) {
        await _ensureCommentsNode(pm, target.jid, postId);
      }
    }
    try {
      final result = await pm.publish(
        target.jid,
        target.node,
        entry,
        id: commentId,
      );
      if (result.isType<PubSubError>()) return false;
      _notifyCommentChange(target.jid.toString(), target.node);
      return true;
    } catch (e) {
      _log.warning('publishComment failed: $e');
      return false;
    }
  }

  /// Retracts a comment or like from [post]'s comments node.
  Future<bool> retractComment(BlogPost post, BlogComment comment) async {
    final pm = session.xmpp.pubsub;
    if (!_connected || pm == null) return false;
    final target = parseMicroblogPubsubUri(post.commentsNodeUri);
    if (target == null) return false;
    try {
      final result = await pm.retract(
        target.jid,
        target.node,
        comment.id,
        notify: true,
      );
      if (result.isType<PubSubError>()) return false;
      _notifyCommentChange(target.jid.toString(), target.node);
      return true;
    } catch (e) {
      _log.warning('retractComment failed: $e');
      return false;
    }
  }

  /// Loads comments and likes from [post]'s comments node.
  Future<BlogDiscussion> loadDiscussion(BlogPost post) async {
    final pm = session.xmpp.pubsub;
    if (!_connected || pm == null) return BlogDiscussion.empty;
    final target = parseMicroblogPubsubUri(post.commentsNodeUri);
    if (target == null) return BlogDiscussion.empty;
    try {
      final result = await pm.getItems(target.jid, target.node);
      if (result.isType<PubSubError>()) return BlogDiscussion.empty;
      final comments = <BlogComment>[];
      final likes = <BlogComment>[];
      for (final item in result.get<List<PubSubItem>>()) {
        final parsed = parseMicroblogComment(
          item.payload,
          itemId: item.id,
          stampedPublisher: item.publisher,
        );
        if (parsed == null) continue;
        final comment = BlogComment(
          id: parsed.id,
          title: parsed.title,
          author: parsed.author,
          published: parsed.published,
        );
        if (comment.isLike) {
          likes.add(comment);
        } else {
          comments.add(comment);
        }
      }
      comments.sort((a, b) {
        final left = a.published;
        final right = b.published;
        if (left == null && right == null) return 0;
        if (left == null) return -1;
        if (right == null) return 1;
        return left.compareTo(right);
      });
      return BlogDiscussion(comments: comments, likes: likes);
    } catch (e) {
      _log.fine('could not load blog comments: $e');
      return BlogDiscussion.empty;
    }
  }

  BlogPost _toDomain(MicroblogPost post) {
    var type = post.attachmentType;
    final url = post.attachmentUrl;
    if ((type == null || type.trim().isEmpty) && url != null) {
      final path = Uri.tryParse(url)?.path ?? '';
      type = lookupMimeType(path);
    }
    return BlogPost(
      id: post.id,
      author: post.author,
      title: post.title,
      content: post.content,
      published: post.published,
      commentsNodeUri: post.commentsNodeUri,
      attachmentUrl: url,
      attachmentType: type,
      linkUrl: post.linkUrl,
    );
  }
}
