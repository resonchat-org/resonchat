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
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/overlays/confirmation_dialog.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/widgets/list_cell.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/blog/xmpp/blog_composer_page.dart';
import 'package:resonchat/ui_features/blog/xmpp/blog_media.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';

enum _ShareAction { copyText, copyLink }

Future<void> _copyPost(
  BuildContext context,
  BlogPost post,
  _ShareAction action,
) async {
  final full = action == _ShareAction.copyText;
  final text = [
    if (full && post.title.trim().isNotEmpty) post.title.trim(),
    if (full && post.content.trim().isNotEmpty) post.content.trim(),
    blogPostShareUri(post),
  ].join('\n');
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  AppNotice.of(context)
      .info(full ? context.l10n.copied : context.l10n.postLinkCopied);
}

Future<void> _showPostMenu(
  BuildContext context,
  BlogPost post, {
  Offset? position,
  VoidCallback? onEdit,
  VoidCallback? onRetract,
}) async {
  final l10n = context.l10n;
  final entries = <AppMenuEntry<VoidCallback>>[
    AppMenuEntry(
      value: () => unawaited(_copyPost(context, post, _ShareAction.copyText)),
      label: l10n.copyPostText,
      icon: Icons.copy,
    ),
    AppMenuEntry(
      value: () => unawaited(_copyPost(context, post, _ShareAction.copyLink)),
      label: l10n.copyPostLink,
      icon: Icons.link,
    ),
    if (onEdit != null)
      AppMenuEntry(
        value: onEdit,
        label: l10n.editPost,
        icon: Icons.edit_outlined,
        dividerBefore: true,
      ),
    if (onRetract != null)
      AppMenuEntry(
        value: onRetract,
        label: l10n.retractPost,
        icon: Icons.delete_outline,
        danger: true,
      ),
  ];
  final VoidCallback? picked;
  if (position != null) {
    picked = await showAppContextMenuAt(
      context,
      globalPosition: position,
      entries: entries,
    );
  } else {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    picked = await showAppContextMenu(
      context,
      anchor:
          button.localToGlobal(Offset.zero, ancestor: overlay) & button.size,
      entries: entries,
    );
  }
  if (context.mounted) picked?.call();
}

String _authorName(WidgetRef ref, BlogPostEntry entry) {
  final account = entry.account;
  final author = entry.post.author;
  final key = normalizeBlogJid(author);
  if (normalizeBlogJid(account.userId) == key) {
    return account.displayName.trim().isEmpty
        ? account.userId
        : account.displayName.trim();
  }
  final roster = ref.watch(rosterProvider).value ?? const [];
  return roster
          .where(
            (c) =>
                c.account.id == account.id && normalizeBlogJid(c.userId) == key,
          )
          .firstOrNull
          ?.displayName ??
      author;
}

String _summary(String content) {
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

String _formatTime(BuildContext context, DateTime date) {
  final local = date.toLocal();
  final ml = MaterialLocalizations.of(context);
  final time = ml.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${ml.formatShortDate(local)} $time';
}

/// A lightweight list row: only the open post subscribes to its discussion.
class BlogPostPreview extends ConsumerWidget {
  const BlogPostPreview({
    super.key,
    required this.entry,
    required this.showAccount,
    required this.selected,
    required this.onTap,
  });

  final BlogPostEntry entry;
  final bool showAccount;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final post = entry.post;
    final author = _authorName(ref, entry);
    final date = post.published.toLocal();
    final title = post.title.trim();
    final preview = title.isEmpty ? _summary(post.content) : title;
    final muted = selected
        ? scheme.onPrimaryContainer
        : scheme.onSurfaceVariant;
    return GestureDetector(
      onSecondaryTapUp: (event) => unawaited(
        _showPostMenu(context, post, position: event.globalPosition),
      ),
      child: Semantics(
        selected: selected,
        child: ListCell(
          roundedSelection: true,
          selected: selected,
          onTap: onTap,
          leading: AccountRing(
            accountId: entry.account.id,
            show: showAccount,
            child: ContactAvatar(
              accountId: entry.account.id,
              jid: post.author,
              title: author,
              radius: AppDimens.avatarChats / 2,
            ),
          ),
          title: author,
          titleTrailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (post.hasAttachment)
                Icon(
                  post.hasImage ? Icons.image_outlined : Icons.attach_file,
                  size: 16,
                  color: muted,
                ),
              Tooltip(
                message: _formatTime(context, date),
                child: Text(
                  DateUtils.isSameDay(date, DateTime.now())
                      ? MaterialLocalizations.of(context).formatTimeOfDay(
                          TimeOfDay.fromDateTime(date),
                          alwaysUse24HourFormat:
                              MediaQuery.alwaysUse24HourFormatOf(context),
                        )
                      : context.l10n.chatListDate(date),
                  style: theme.textTheme.labelSmall?.copyWith(color: muted),
                ),
              ),
            ],
          ),
          subtitle: Text(
            preview.isNotEmpty
                ? preview
                : post.linkUrl ??
                      (post.hasAttachment
                          ? blogAttachmentName(
                              post.attachmentUrl!,
                              post.attachmentType,
                            )
                          : context.l10n.blogPost),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          ),
        ),
      ),
    );
  }
}

class BlogPostCard extends ConsumerStatefulWidget {
  const BlogPostCard({
    super.key,
    required this.entry,
    this.onTagTap,
    this.showAccount = false,
    this.onClose,
  });

  final BlogPostEntry entry;
  final ValueChanged<String>? onTagTap;
  final bool showAccount;

  /// In the reading pane the post stays open and has a dedicated close action.
  final VoidCallback? onClose;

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
    if (widget.onClose != null) {
      _expanded = true;
      unawaited(_loadDiscussion());
    }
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
      if (await session.contacts.hasContact(_post.author)) {
        candidates.add(session);
      }
    }
    if (!mounted) return null;
    if (candidates.isEmpty) {
      AppNotice.of(context).error(l10n.noAccountReady);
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
    if (ok) {
      AppNotice.of(context).success(l10n.postRetracted);
    } else {
      AppNotice.of(context).error(l10n.errorRetractingPost);
    }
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
        AppNotice.of(context).error(l10n.errorRemovingLike);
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
      AppNotice.of(context).error(l10n.errorLikingPost);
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
      AppNotice.of(context).error(l10n.noAccountReady);
      return;
    }
    setState(() => _busy = true);
    final ok = await target.blog.retractComment(_post, comment);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      await _loadDiscussion();
    } else {
      AppNotice.of(context).error(l10n.errorRetractingComment);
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
    await _copyPost(context, _post, choice);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final post = _post;
    final isOwn =
        normalizeBlogJid(_account.userId) == normalizeBlogJid(post.author);
    final authorName = _authorName(ref, widget.entry);
    final time = _formatTime(context, post.published);
    final reader = widget.onClose != null;
    final bodyStyle = reader
        ? theme.textTheme.bodyLarge?.copyWith(height: 1.6)
        : theme.textTheme.bodyMedium?.copyWith(height: 1.45);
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

    final avatar = ContactAvatar(
      accountId: _account.id,
      jid: post.author,
      title: authorName,
      radius: reader ? 16 : 20,
    );
    final header = Row(
      children: [
        if (reader)
          AccountRing(
            accountId: _account.id,
            show: widget.showAccount,
            child: avatar,
          )
        else
          avatar,
        SizedBox(width: reader ? 10 : 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                authorName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (!reader) const SizedBox(height: 2),
              Text(
                time,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (widget.showAccount && !reader)
                AccountInlineLabel.forAccount(_account),
            ],
          ),
        ),
        if (isOwn && !reader) ...[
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
    );
    final article = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!reader) header,
        if (post.title.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  post.title,
                  style: reader
                      ? theme.textTheme.headlineSmall
                      : theme.textTheme.titleMedium?.copyWith(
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
          SizedBox(height: reader ? 16 : 8),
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
          if (post.linkUrl != null && post.linkUrl!.trim().isNotEmpty) ...[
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
                    _busy || _loadingDiscussion || post.commentsNodeUri == null
                    ? null
                    : () => unawaited(_toggleLike()),
                onLongPress: likes.isEmpty ? null : () => _showLikes(likes),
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
              Builder(
                builder: (anchor) => TextButton.icon(
                  onPressed: () => unawaited(
                    reader ? _showPostMenu(anchor, post) : _share(),
                  ),
                  icon: const Icon(Icons.share_outlined, size: 19),
                  label: Text(l10n.forward),
                ),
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
    );

    if (reader) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: AppDimens.chatToolbarHeight(context),
            child: AppBar(
              primary: false,
              automaticallyImplyLeading: false,
              toolbarHeight: AppDimens.chatToolbarHeight(context),
              titleSpacing: 12,
              backgroundColor: scheme.surface,
              foregroundColor: scheme.onSurface,
              actionsIconTheme: IconThemeData(
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              title: header,
              actions: [
                IconButton(
                  tooltip: l10n.close,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
                Builder(
                  builder: (anchor) => IconButton(
                    tooltip: l10n.moreOptions,
                    icon: const Icon(Icons.more_vert),
                    onPressed: _busy
                        ? null
                        : () => unawaited(
                            _showPostMenu(
                              anchor,
                              post,
                              onEdit: isOwn
                                  ? () =>
                                        unawaited(_openComposer(comment: false))
                                  : null,
                              onRetract: isOwn
                                  ? () => unawaited(_retractPost())
                                  : null,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 36),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: SelectionArea(child: article),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return ExpressiveCard(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      padding: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      child: InkWell(
        onTap: () => unawaited(_toggleExpanded()),
        child: Padding(padding: const EdgeInsets.all(16), child: article),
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
