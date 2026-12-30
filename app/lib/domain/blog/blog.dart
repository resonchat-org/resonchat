// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Domain values for XEP-0277 microblog posts, comments and likes.

import 'package:moxxmpp/moxxmpp.dart'
    show microblogPostShareUri, parseMicroblogPubsubUri;

import 'package:resonchat/domain/account/account.dart';

class BlogPost {
  const BlogPost({
    required this.id,
    required this.author,
    required this.title,
    required this.content,
    required this.published,
    this.commentsNodeUri,
    this.attachmentUrl,
    this.attachmentType,
    this.linkUrl,
  });

  final String id;

  /// Bare JID of the publisher.
  final String author;
  final String title;
  final String content;
  final DateTime published;
  final String? commentsNodeUri;
  final String? attachmentUrl;
  final String? attachmentType;
  final String? linkUrl;

  bool get hasAttachment =>
      attachmentUrl != null && attachmentUrl!.trim().isNotEmpty;

  bool get hasImage {
    if (!hasAttachment) return false;
    final type = attachmentType?.toLowerCase() ?? '';
    if (type.startsWith('image/')) return true;
    final path = Uri.tryParse(attachmentUrl!)?.path.toLowerCase() ?? '';
    return path.endsWith('.png') ||
        path.endsWith('.jpg') ||
        path.endsWith('.jpeg') ||
        path.endsWith('.gif') ||
        path.endsWith('.webp') ||
        path.endsWith('.bmp') ||
        path.endsWith('.avif');
  }

  bool sameIdentity(String otherAuthor, String otherId) =>
      author.toLowerCase() == otherAuthor.toLowerCase() && id == otherId;

  BlogPost copyWith({
    String? id,
    String? author,
    String? title,
    String? content,
    DateTime? published,
    String? commentsNodeUri,
    String? attachmentUrl,
    String? attachmentType,
    String? linkUrl,
    bool clearAttachment = false,
    bool clearLink = false,
    bool clearCommentsNode = false,
  }) => BlogPost(
    id: id ?? this.id,
    author: author ?? this.author,
    title: title ?? this.title,
    content: content ?? this.content,
    published: published ?? this.published,
    commentsNodeUri: clearCommentsNode
        ? null
        : commentsNodeUri ?? this.commentsNodeUri,
    attachmentUrl: clearAttachment ? null : attachmentUrl ?? this.attachmentUrl,
    attachmentType: clearAttachment
        ? null
        : attachmentType ?? this.attachmentType,
    linkUrl: clearLink ? null : linkUrl ?? this.linkUrl,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'author': author,
    'title': title,
    'content': content,
    'published': published.toUtc().toIso8601String(),
    if (commentsNodeUri != null) 'commentsNodeUri': commentsNodeUri,
    if (attachmentUrl != null) 'attachmentUrl': attachmentUrl,
    if (attachmentType != null) 'attachmentType': attachmentType,
    if (linkUrl != null) 'linkUrl': linkUrl,
  };

  static BlogPost? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final author = raw['author'];
    final title = raw['title'];
    final content = raw['content'];
    final publishedRaw = raw['published'];
    if (id is! String ||
        id.isEmpty ||
        author is! String ||
        author.isEmpty ||
        publishedRaw is! String) {
      return null;
    }
    final published = DateTime.tryParse(publishedRaw);
    if (published == null) return null;
    String? optional(String key) {
      final value = raw[key];
      return value is String && value.isNotEmpty ? value : null;
    }

    return BlogPost(
      id: id,
      author: author,
      title: title is String ? title : '',
      content: content is String ? content : '',
      published: published.toUtc(),
      commentsNodeUri: optional('commentsNodeUri'),
      attachmentUrl: optional('attachmentUrl'),
      attachmentType: optional('attachmentType'),
      linkUrl: optional('linkUrl'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BlogPost &&
      other.id == id &&
      other.author.toLowerCase() == author.toLowerCase() &&
      other.title == title &&
      other.content == content &&
      other.published == published &&
      other.commentsNodeUri == commentsNodeUri &&
      other.attachmentUrl == attachmentUrl &&
      other.attachmentType == attachmentType &&
      other.linkUrl == linkUrl;

  @override
  int get hashCode => Object.hash(
    id,
    author.toLowerCase(),
    title,
    content,
    published,
    commentsNodeUri,
    attachmentUrl,
    attachmentType,
    linkUrl,
  );
}

/// One comment or like on a post's comments node.
class BlogComment {
  const BlogComment({
    required this.id,
    required this.title,
    this.author,
    this.published,
  });

  final String id;
  final String title;

  /// Bare JID from the Atom author, or the server-stamped publisher.
  final String? author;
  final DateTime? published;

  bool get isLike => title == '\u2665';
}

typedef BlogCommentTarget = ({String jid, String node});

class BlogDiscussion {
  const BlogDiscussion({required this.comments, required this.likes});

  final List<BlogComment> comments;
  final List<BlogComment> likes;

  static const empty = BlogDiscussion(
    comments: <BlogComment>[],
    likes: <BlogComment>[],
  );
}

/// A post paired with the local account whose session cached and fetched it.
class BlogPostEntry {
  const BlogPostEntry({required this.account, required this.post});

  final Account account;
  final BlogPost post;
}

/// A mutual contact whose blog the user does not follow yet.
class BlogFollowSuggestion {
  const BlogFollowSuggestion({
    required this.account,
    required this.jid,
    required this.name,
  });

  final Account account;
  final String jid;
  final String name;

  String get displayName => name.trim().isEmpty ? jid : name.trim();
}

/// Resolves a post's comments-node URI into its (service JID, node) identity.
BlogCommentTarget? blogCommentTarget(String? commentsNodeUri) {
  final parsed = parseMicroblogPubsubUri(commentsNodeUri);
  if (parsed == null) return null;
  return (jid: parsed.jid.toString().toLowerCase(), node: parsed.node);
}

/// Share link for a post: `xmpp:owner?;node=urn:xmpp:microblog:0;item=id`.
String blogPostShareUri(BlogPost post) =>
    microblogPostShareUri(ownerJid: post.author, postId: post.id);

/// Case-folded bare JID used as the follow-set key, or null when not a JID.
String? normalizeBlogJid(String raw) {
  var value = raw.trim();
  if (value.toLowerCase().startsWith('xmpp:')) value = value.substring(5);
  final slash = value.indexOf('/');
  if (slash >= 0) value = value.substring(0, slash);
  if (value.isEmpty || !value.contains('@')) return null;
  if (value.contains(RegExp(r'''[\s<>"'&]'''))) return null;
  final at = value.indexOf('@');
  if (at <= 0 || at == value.length - 1) return null;
  return value.toLowerCase();
}

/// Newest first, with a stable order for posts published at the same time.
int compareBlogPosts(BlogPost a, BlogPost b) {
  final time = b.published.compareTo(a.published);
  if (time != 0) return time;
  final author = a.author.toLowerCase().compareTo(b.author.toLowerCase());
  return author != 0 ? author : a.id.compareTo(b.id);
}
