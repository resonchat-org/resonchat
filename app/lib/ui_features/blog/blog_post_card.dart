// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// One XEP-0277 post card. Collapsed shows author/title/summary; expanding
// reveals the full Markdown body, attachment/link, like/comment/share actions
// and the comments node.

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/blog/blog.dart';
import 'package:resonchat/domain/blog/blog_store.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/blog/blog_composer_page.dart';
import 'package:resonchat/ui_features/blog/blog_media.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';
import 'package:resonchat/ui_features/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui_features/expressive.dart';

enum _ShareAction { copyText, copyLink }

class BlogPostCard extends ConsumerStatefulWidget {
  const BlogPostCard({
    super.key,
    required this.entry,
    this.onTagTap,
    this.showAccount = false,
  });

  final BlogPostEntry entry;
  final ValueChanged<String>? onTagTap;
  final bool showAccount;

  @override
  ConsumerState<BlogPostCard> createState() => _BlogPostCardState();
}

class _BlogPostCardState extends ConsumerState<BlogPostCard> {
  bool _expanded = false;
  bool _loadingDiscussion = false;
  bool _busy = false;
  BlogDiscussion? _discussion;
  StreamSubscription<BlogCommentTarget>? _commentSub;

  BlogPost get _post => widget.entry.post;
  Account get _account => widget.entry.account;

  @override
  void initState() {
    super.initState();
    _listenToComments();
  }

  @override
  void didUpdateWidget(covariant BlogPostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.account.id != widget.entry.account.id ||
        oldWidget.entry.post.commentsNodeUri !=
            widget.entry.post.commentsNodeUri) {
      unawaited(_commentSub?.cancel());
      _commentSub = null;
      _discussion = null;
      if (_expanded) unawaited(_loadDiscussion());
      _listenToComments();
    }
  }

  void _listenToComments() {
    final session = ref.read(accountHubProvider).session(_account.id);
    if (session is! XmppSession) return;
    _commentSub = session.blog.commentChanges.listen((target) {
      if (!mounted || !_expanded) return;
      final mine = blogCommentTarget(_post.commentsNodeUri);
      if (mine != null && mine == target) {
        unawaited(_loadDiscussion(silent: true));
      }
    });
  }

  @override
  void dispose() {
    unawaited(_commentSub?.cancel());
    super.dispose();
  }

  Future<void> _toggleExpanded() async {
    if (_busy) return;
    setState(() => _expanded = !_expanded);
    if (_expanded && _discussion == null) {
      await _loadDiscussion();
    }
  }

  Future<void> _loadDiscussion({bool silent = false}) async {
    if (_loadingDiscussion) return;
    final session = ref.read(accountHubProvider).session(_account.id);
    if (session is! XmppSession) return;
    if (!silent) setState(() => _loadingDiscussion = true);
    final result = await session.blog.loadDiscussion(_post);
    if (!mounted) return;
    setState(() {
      _discussion = result;
      _loadingDiscussion = false;
    });
  }

  String _nameFor(String? jid, AppLocalizations l10n) {
    if (jid == null || jid.trim().isEmpty) return l10n.unknownAuthor;
    final key = normalizeBlogJid(jid);
    if (key == null) return jid;
    final hub = ref.read(accountHubProvider);
    for (final account in hub.accounts) {
      if (normalizeBlogJid(account.userId) == key) {
        return account.displayName.trim().isEmpty
            ? account.userId
            : account.displayName.trim();
      }
    }
    final roster = ref.read(rosterProvider).value ?? const [];
    for (final contact in roster) {
      if (normalizeBlogJid(contact.userId) == key) return contact.displayName;
    }
    return jid;
  }

  Future<XmppSession?> _pickInteractionSession(String title) async {
    final l10n = context.l10n;
    final hub = ref.read(accountHubProvider);
    final authorKey = normalizeBlogJid(_post.author);
    final candidates = <XmppSession>[];
    for (final session in hub.sessions.whereType<XmppSession>()) {
      if (session.status != ConnectionStatus.connected) continue;
      final ownKey = normalizeBlogJid(session.account.userId);
      if (ownKey == authorKey) {
        candidates.add(session);
        continue;
      }
      if (await session.db.rosterEntry(_post.author) != null) {
        candidates.add(session);
      }
    }
    if (!mounted) return null;
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noAccountReady)));
      return null;
    }
    if (candidates.length == 1) return candidates.first;
    return pickOption<XmppSession>(
      context,
      title: title,
      options: candidates,
      label: (s) => s.account.label,
      subtitle: (s) => s.account.userId,
    );
  }

  Future<void> _openComposer({required bool comment}) async {
    if (_busy) return;
    final l10n = context.l10n;
    final String accountId;
    if (comment) {
      final session = await _pickInteractionSession(
        l10n.selectAccountForComment,
      );
      if (!mounted || session == null) return;
      accountId = session.account.id;
    } else {
      accountId = _account.id;
    }
    if (!mounted) return;
    final result = await AppNavigator.of(context).openTaskForResult<bool>(
      DesktopTask.blogCompose,
      (_) => BlogComposerPage(
        accountId: accountId,
        replyTo: comment ? _post : null,
        editing: comment ? null : _post,
      ),
    );
    if (!mounted || result != true) return;
    if (comment && _expanded) await _loadDiscussion();
  }

  Future<void> _retractPost() async {
    if (_busy) return;
    final l10n = context.l10n;
    final confirmed = await showConfirmationDialog(
      context,
      title: l10n.retractPost,
      body: l10n.retractPostConfirm,
      actionLabel: l10n.retractMessage,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final session = ref.read(accountHubProvider).session(_account.id);
    if (session is! XmppSession) return;
    setState(() => _busy = true);
    final ok = await session.blog.retractPost(_post);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? l10n.postRetracted : l10n.errorRetractingPost),
      ),
    );
  }

  Future<void> _toggleLike() async {
    if (_busy || _loadingDiscussion) return;
    final l10n = context.l10n;
    final likes = _discussion?.likes ?? const <BlogComment>[];
    final hub = ref.read(accountHubProvider);

    XmppSession? liker;
    BlogComment? myLike;
    for (final session in hub.sessions.whereType<XmppSession>()) {
      if (session.status != ConnectionStatus.connected) continue;
      final key = normalizeBlogJid(session.account.userId);
      for (final like in likes) {
        if (like.author != null && normalizeBlogJid(like.author!) == key) {
          liker = session;
          myLike = like;
          break;
        }
      }
      if (myLike != null) break;
    }

    if (myLike != null && liker != null) {
      setState(() => _busy = true);
      final ok = await liker.blog.retractComment(_post, myLike);
      if (!mounted) return;
      setState(() => _busy = false);
      if (ok) {
        await _loadDiscussion();
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l10n.errorRemovingLike)));
      }
      return;
    }

    final session = await _pickInteractionSession(l10n.selectAccountForLike);
    if (!mounted || session == null) return;
    setState(() => _busy = true);
    final ok = await session.blog.publishComment(_post, '\u2665');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      await _loadDiscussion();
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.errorLikingPost)));
    }
  }

  bool _canRetractComment(BlogComment comment) {
    final hub = ref.read(accountHubProvider);
    final postKey = normalizeBlogJid(_post.author);
    final commentKey = normalizeBlogJid(comment.author ?? '');
    for (final session in hub.sessions.whereType<XmppSession>()) {
      if (session.status != ConnectionStatus.connected) continue;
      final own = normalizeBlogJid(session.account.userId);
      if (own == postKey || (commentKey != null && own == commentKey)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _retractComment(BlogComment comment) async {
    if (_busy) return;
    final l10n = context.l10n;
    final confirmed = await showConfirmationDialog(
      context,
      title: l10n.retractComment,
      body: l10n.retractCommentConfirm,
      actionLabel: l10n.retractMessage,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final hub = ref.read(accountHubProvider);
    final postKey = normalizeBlogJid(_post.author);
    final commentKey = normalizeBlogJid(comment.author ?? '');
    XmppSession? target;
    for (final session in hub.sessions.whereType<XmppSession>()) {
      if (session.status != ConnectionStatus.connected) continue;
      final own = normalizeBlogJid(session.account.userId);
      if (commentKey != null && own == commentKey) {
        target = session;
        break;
      }
      if (own == postKey) target ??= session;
    }
    if (target == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.noAccountReady)));
      return;
    }
    setState(() => _busy = true);
    final ok = await target.blog.retractComment(_post, comment);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      await _loadDiscussion();
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.errorRetractingComment)));
    }
  }

  void _showLikes(List<BlogComment> likes) {
    if (likes.isEmpty) return;
    final l10n = context.l10n;
    unawaited(
      showAdaptivePanel<void>(
        context: context,
        title: l10n.likedByTitle(likes.length),
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final like in likes)
              if (like.author != null)
                ListTile(
                  leading: ContactAvatar(
                    accountId: _account.id,
                    jid: like.author!,
                    title: _nameFor(like.author, l10n),
                    radius: 18,
                  ),
                  title: Text(_nameFor(like.author, l10n)),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _share() async {
    final l10n = context.l10n;
    final choice = await showAdaptiveForm<_ShareAction>(
      context: context,
      size: FormSize.regular,
      builder: (ctx) => AdaptiveDialog(
        title: Text(l10n.sharePost),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy),
              title: Text(l10n.copyPostText),
              onTap: () => Navigator.pop(ctx, _ShareAction.copyText),
            ),
            ListTile(
              leading: const Icon(Icons.link),
              title: Text(l10n.copyPostLink),
              onTap: () => Navigator.pop(ctx, _ShareAction.copyLink),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == _ShareAction.copyText) {
      final text = [
        if (_post.title.trim().isNotEmpty) _post.title.trim(),
        if (_post.content.trim().isNotEmpty) _post.content.trim(),
        blogPostShareUri(_post),
      ].join('\n');
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.copied)));
    } else {
      await Clipboard.setData(ClipboardData(text: blogPostShareUri(_post)));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.postLinkCopied)));
    }
  }

  static String _summary(String content) {
    var value = content.trim();
    value = value
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAllMapped(
          RegExp(r'!?\[([^\]]*)\]\([^)]*\)'),
          (m) => m.group(1) ?? '',
        )
        .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
        .replaceAll(RegExp(r'[*_~`>]'), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return value.trim();
  }

  static String _formatTime(BuildContext context, DateTime date) {
    final local = date.toLocal();
    final ml = MaterialLocalizations.of(context);
    final time = ml.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '${ml.formatShortDate(local)} $time';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final post = _post;
    final isOwn =
        normalizeBlogJid(_account.userId) == normalizeBlogJid(post.author);
    final roster = ref.watch(rosterProvider).value ?? const [];
    String authorName;
    if (isOwn) {
      authorName = _account.displayName.trim().isEmpty
          ? _account.userId
          : _account.displayName.trim();
    } else {
      final key = normalizeBlogJid(post.author);
      authorName =
          roster
              .where(
                (c) =>
                    c.account.id == _account.id &&
                    normalizeBlogJid(c.userId) == key,
              )
              .firstOrNull
              ?.displayName ??
          post.author;
    }
    final time = _formatTime(context, post.published);
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(height: 1.45);
    final attachmentLabel = post.hasAttachment
        ? blogAttachmentName(post.attachmentUrl!, post.attachmentType)
        : null;
    final discussion = _discussion;
    final likes = discussion?.likes ?? const <BlogComment>[];
    final comments = discussion?.comments ?? const <BlogComment>[];
    final localKeys = {
      for (final account in ref.watch(accountHubProvider).accounts)
        ?normalizeBlogJid(account.userId),
    };
    final liked = likes.any(
      (like) =>
          like.author != null &&
          localKeys.contains(normalizeBlogJid(like.author!)),
    );
    final busyIndicator = _loadingDiscussion
        ? Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(
              minHeight: 2,
              borderRadius: BorderRadius.circular(2),
            ),
          )
        : null;

    return ExpressiveCard(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      padding: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      child: InkWell(
        onTap: () => unawaited(_toggleExpanded()),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ContactAvatar(
                    accountId: _account.id,
                    jid: post.author,
                    title: authorName,
                    radius: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          authorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          time,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (widget.showAccount)
                          AccountInlineLabel.forAccount(_account),
                      ],
                    ),
                  ),
                  if (isOwn) ...[
                    IconButton(
                      tooltip: l10n.editPost,
                      visualDensity: VisualDensity.compact,
                      onPressed: _busy
                          ? null
                          : () => unawaited(_openComposer(comment: false)),
                      icon: const Icon(Icons.edit_outlined, size: 20),
                    ),
                    IconButton(
                      tooltip: l10n.retractPost,
                      visualDensity: VisualDensity.compact,
                      color: scheme.error,
                      onPressed: _busy ? null : () => unawaited(_retractPost()),
                      icon: const Icon(Icons.delete_outline, size: 20),
                    ),
                  ],
                ],
              ),
              if (post.title.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        post.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (post.hasAttachment && !_expanded) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: l10n.attachFile,
                        child: Icon(
                          Icons.attach_file,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              if (post.content.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                if (_expanded)
                  LinkifiedText(
                    text: post.content,
                    style: bodyStyle ?? const TextStyle(),
                  )
                else
                  Text(
                    _summary(post.content),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: bodyStyle?.copyWith(color: scheme.onSurface),
                  ),
              ],
              if (_expanded) ...[
                Builder(
                  builder: (_) {
                    final tags =
                        RegExp(
                              r'(?<![\p{L}\p{N}_#@/&])#([\p{L}\p{N}_]+)',
                              unicode: true,
                            )
                            .allMatches('${post.title}\n${post.content}')
                            .map((m) => m.group(1)!.toLowerCase())
                            .toSet()
                            .toList();
                    if (tags.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in tags)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              label: Text('#$tag'),
                              onPressed: widget.onTagTap == null
                                  ? null
                                  : () => widget.onTagTap!('#$tag'),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                if (post.linkUrl != null &&
                    post.linkUrl!.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: () =>
                        unawaited(activateMessageLink(context, post.linkUrl!)),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Icon(Icons.link, size: 18, color: scheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              post.linkUrl!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.primary,
                                decoration: TextDecoration.underline,
                                decorationColor: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (post.hasAttachment) ...[
                  const SizedBox(height: 12),
                  if (post.hasImage)
                    BlogImage(accountId: _account.id, url: post.attachmentUrl!)
                  else
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.insert_drive_file_outlined,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              attachmentLabel!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          IconButton(
                            tooltip: l10n.openAttachment,
                            onPressed: () => unawaited(
                              activateMessageLink(context, post.attachmentUrl!),
                            ),
                            icon: const Icon(Icons.open_in_new, size: 20),
                          ),
                          IconButton(
                            tooltip: l10n.downloadFile,
                            onPressed: () => unawaited(
                              downloadBlogAttachment(
                                context,
                                ref,
                                accountId: _account.id,
                                url: post.attachmentUrl!,
                                mime: post.attachmentType,
                                attachmentType: post.attachmentType,
                              ),
                            ),
                            icon: const Icon(Icons.download_outlined, size: 20),
                          ),
                        ],
                      ),
                    ),
                  if (post.hasImage)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton.icon(
                        onPressed: () => unawaited(
                          downloadBlogAttachment(
                            context,
                            ref,
                            accountId: _account.id,
                            url: post.attachmentUrl!,
                            mime: post.attachmentType,
                            attachmentType: post.attachmentType,
                          ),
                        ),
                        icon: const Icon(Icons.download_outlined, size: 18),
                        label: Text(l10n.downloadFile),
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed:
                          _busy ||
                              _loadingDiscussion ||
                              post.commentsNodeUri == null
                          ? null
                          : () => unawaited(_toggleLike()),
                      onLongPress: likes.isEmpty
                          ? null
                          : () => _showLikes(likes),
                      icon: Icon(
                        liked ? Icons.favorite : Icons.favorite_border,
                        size: 20,
                        color: scheme.primary,
                      ),
                      label: Text('${likes.length}'),
                    ),
                    TextButton.icon(
                      onPressed: _busy || post.commentsNodeUri == null
                          ? null
                          : () => unawaited(_openComposer(comment: true)),
                      icon: const Icon(Icons.mode_comment_outlined, size: 19),
                      label: Text(l10n.commentAction),
                    ),
                    TextButton.icon(
                      onPressed: () => unawaited(_share()),
                      icon: const Icon(Icons.share_outlined, size: 19),
                      label: Text(l10n.forward),
                    ),
                  ],
                ),
                ?busyIndicator,
                if (discussion != null && comments.isNotEmpty) ...[
                  Divider(height: 20, color: scheme.outlineVariant),
                  for (final comment in comments)
                    _commentRow(context, comment, theme, scheme, l10n),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _commentRow(
    BuildContext context,
    BlogComment comment,
    ThemeData theme,
    ColorScheme scheme,
    AppLocalizations l10n,
  ) {
    final author = comment.author;
    final name = _nameFor(author, l10n);
    final canRetract = _canRetractComment(comment);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ContactAvatar(
            accountId: _account.id,
            jid: author ?? _post.author,
            title: name,
            radius: 16,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (comment.published != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          _formatTime(context, comment.published!),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (canRetract)
                      IconButton(
                        tooltip: l10n.retractComment,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: _busy
                            ? null
                            : () => unawaited(_retractComment(comment)),
                        icon: Icon(
                          Icons.delete_outline,
                          size: 17,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                LinkifiedText(
                  text: comment.title,
                  style: theme.textTheme.bodyMedium ?? const TextStyle(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
