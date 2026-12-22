// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// One row of the chat list. The shared layout lives in [DialogCell]; this
// file adds the conversation's encryption track, unread count, and flags.
//
// Trailing swipe follows Telegram DialogsActivity.SwipeController: reveal an
// action pane (flutter_slidable), then tap — never fire on release alone.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';
import 'package:resonchat/ui_features/dialog_cell.dart';

class ChatRow extends ConsumerWidget {
  const ChatRow({
    super.key,
    required this.entry,
    required this.onOpen,
    this.showAccountChrome = true,
    this.selected = false,
  });

  final AccountChat entry;
  final VoidCallback onOpen;

  /// Account halo and via label when the list mixes more than one account.
  final bool showAccountChrome;

  /// Column-mode highlight for the open conversation.
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tg = context.appColors;
    final chat = entry.chat;
    final chatKey = entry.ref.key;
    final accent = accountAccent(entry.account.userId);
    final multi = ref.watch(accountHubProvider).accounts.length > 1;
    final title = chat.conversationName;
    final track = ref.watch(
      conversationEncryptionProvider((chatKey, chat.canEncrypt)),
    );
    final preview = ref.watch(lastMessageProvider(chatKey));
    final ongoing =
        entry.account.protocol == ProtocolId.matrix &&
        ref.watch(
          callEntryProvider(entry.ref).select((value) => value?.active == true),
        );
    final typing =
        ref.watch(contactTypingProvider(chatKey)).value ==
        TypingState.composing;
    final locked = track?.enabled ?? false;
    final notifyMode = chat.notifyMode;
    final silenced = notifyMode.isSilenced;
    final l10n = context.l10n;
    // Fully muted only for this shortcut (never ↔ all). Highlights stays in
    // the room/contact profile.
    final fullyMuted = notifyMode == ChatNotifyMode.never;
    final hasUnread = chat.unreadCount > 0 || chat.unreadMentions > 0;

    // Open restores from archive (Conversations findOrCreate), so archived
    // rows are not slidable. Main list: reveal pin / mute / archive.
    final row = DialogCell(
      onTap: onOpen,
      selected: selected,
      leading: _AccountAvatar(
        chat: chat,
        chatKey: chatKey,
        title: title,
        accent: accent,
        ring: multi && showAccountChrome,
        showPresence: !chat.isGroup,
      ),
      title: title,
      titleWeight: chat.unreadCount > 0 && !silenced
          ? FontWeight.w700
          : FontWeight.w500,
      titleLeading: [
        if (ongoing)
          Tooltip(
            message: l10n.callOngoing,
            child: _Flag(icon: Icons.phone_in_talk, color: tg.accent),
          ),
        if (chat.pinned) _Flag(icon: Icons.push_pin, color: tg.textSecondary),
        if (silenced)
          _Flag(icon: notifyModeIcon(notifyMode), color: tg.textSecondary),
        if (locked) _Flag(icon: Icons.lock, color: tg.accent),
      ],
      // Before the time, as Telegram draws it: the badge is what the user
      // is acting on and the time is context. Mention `@` sits beside the
      // count (DialogCell drawMention + drawCount).
      titleTrailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: motionDuration(context, kMotionFast),
            switchInCurve: kMotionEnter,
            switchOutCurve: kMotionExit,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.72, end: 1).animate(animation),
                child: child,
              ),
            ),
            child: chat.unreadMentions > 0 || chat.unreadCount > 0
                ? Row(
                    key: ValueKey(
                      'unread-${chat.unreadMentions}-${chat.unreadCount}',
                    ),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (chat.unreadMentions > 0) ...[
                        MentionBadge(muted: silenced),
                        const SizedBox(width: 4),
                      ],
                      if (chat.unreadCount > 0) ...[
                        UnreadBadge(count: chat.unreadCount, muted: silenced),
                        const SizedBox(width: 6),
                      ],
                    ],
                  )
                : const SizedBox.shrink(),
          ),
          Text(
            _timeOf(chat.lastActivity),
            style: TextStyle(
              fontSize: AppDimens.timeFontSize,
              color: chat.unreadCount > 0 && !silenced
                  ? tg.accent
                  : tg.textSecondary,
            ),
          ),
        ],
      ),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (multi && showAccountChrome)
            Text(
              accountViaLabel(entry.account.userId),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppDimens.timeFontSize,
                color: accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          Row(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: motionDuration(context, kMotionFast),
                  // Fade the old preview out completely before the new one
                  // starts, rather than superimposing two strings.
                  switchInCurve: kMotionSwapIn,
                  switchOutCurve: kMotionSwapOut,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previous, ?current],
                  ),
                  child: Text(
                    typing ? l10n.typingIndicator : (preview.value ?? ''),
                    key: ValueKey(typing ? 'typing' : (preview.value ?? '')),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppDimens.chatSubtitleFontSize,
                      color: typing ? tg.accent : tg.textSecondary,
                      fontWeight: typing ? FontWeight.w600 : null,
                    ),
                  ),
                ),
              ),
              if (locked)
                Text(
                  track?.label ?? '',
                  style: TextStyle(
                    fontSize: AppDimens.timeFontSize,
                    color: tg.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
      ),
    );

    // Mouse menus and swipe actions share labels, availability and handlers.
    final actions =
        <
          ({
            String label,
            IconData icon,
            Color color,
            ValueChanged<BuildContext> run,
          })
        >[
          if (chat.archived)
            (
              label: l10n.unarchive,
              icon: Icons.unarchive_outlined,
              color: tg.accent,
              run: (ctx) => _restore(ctx, chat),
            )
          else ...[
            (
              label: chat.pinned ? l10n.unpin : l10n.pin,
              icon: chat.pinned ? Icons.push_pin_outlined : Icons.push_pin,
              color: tg.accent,
              run: (ctx) => _togglePinned(ctx, chatKey, chat),
            ),
            (
              label: fullyMuted ? l10n.unmute : l10n.mute,
              icon: fullyMuted
                  ? Icons.notifications_none
                  : Icons.notifications_off,
              color: tg.textSecondary,
              run: (ctx) => _toggleMute(ctx, chatKey, chat, fullyMuted),
            ),
            (
              label: hasUnread ? l10n.markRead : l10n.markUnread,
              icon: hasUnread
                  ? Icons.mark_chat_read_outlined
                  : Icons.mark_chat_unread_outlined,
              color: tg.barBackground,
              run: (ctx) => _toggleUnread(ctx, chatKey, hasUnread),
            ),
            (
              label: l10n.archive,
              icon: Icons.archive_outlined,
              color: tg.danger,
              run: (ctx) => _archive(ctx, chatKey, chat),
            ),
          ],
        ];
    if (AppLayout.of(context) == AppLayout.desktop) {
      return GestureDetector(
        onSecondaryTapUp: (event) async {
          final overlay =
              Navigator.of(context).overlay!.context.findRenderObject()!
                  as RenderBox;
          final point = overlay.globalToLocal(event.globalPosition);
          final index = await showMenu<int>(
            context: context,
            position: RelativeRect.fromSize(point & Size.zero, overlay.size),
            items: [
              for (final (index, action) in actions.indexed)
                PopupMenuItem(
                  value: index,
                  height: 38,
                  child: Row(
                    children: [
                      Icon(action.icon, size: 18),
                      const SizedBox(width: 12),
                      Flexible(child: Text(action.label)),
                    ],
                  ),
                ),
            ],
          );
          if (index != null && context.mounted) actions[index].run(context);
        },
        child: row,
      );
    }
    return Slidable(
      key: ValueKey(
        chat.archived ? 'archived-row-$chatKey' : 'chat-row-$chatKey',
      ),
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: chat.archived ? .28 : .76,
        children: [
          for (final action in actions)
            SlidableAction(
              onPressed: action.run,
              backgroundColor: action.color,
              foregroundColor: Colors.white,
              icon: action.icon,
              label: action.label,
            ),
        ],
      ),
      child: row,
    );
  }

  Future<void> _togglePinned(
    BuildContext context,
    String chatKey,
    Conversation chat,
  ) async {
    await accountHub
        .session(entry.account.id)
        ?.conversations
        .pin(chat.id, !chat.pinned);
    if (context.mounted) await Slidable.of(context)?.close();
  }

  Future<void> _toggleMute(
    BuildContext context,
    String chatKey,
    Conversation chat,
    bool fullyMuted,
  ) async {
    final next = fullyMuted ? ChatNotifyMode.all : ChatNotifyMode.never;
    await accountHub
        .session(entry.account.id)
        ?.conversations
        .setNotifyMode(chat.id, next);
    if (context.mounted) await Slidable.of(context)?.close();
  }

  Future<void> _toggleUnread(
    BuildContext context,
    String chatKey,
    bool currentlyUnread,
  ) async {
    await accountHub
        .session(entry.account.id)
        ?.conversations
        .setUnread(entry.chat.id, !currentlyUnread);
    if (context.mounted) await Slidable.of(context)?.close();
  }

  /// Conversations overview / menu archive.
  Future<void> _restore(BuildContext context, Conversation chat) async {
    await accountHub.session(entry.account.id)?.conversations.restore(chat.id);
    if (context.mounted) await Slidable.of(context)?.close();
  }

  Future<void> _archive(
    BuildContext context,
    String chatKey,
    Conversation chat,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    await accountHub.session(entry.account.id)?.conversations.archive(chat.id);
    if (context.mounted) await Slidable.of(context)?.close();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(l10n.chatArchived),
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () => accountHub
              .session(entry.account.id)
              ?.conversations
              .restore(chat.id),
        ),
      ),
    );
  }

  static String _timeOf(DateTime t) {
    // Empty chats sit at the Unix epoch — no clock to show.
    if (t.millisecondsSinceEpoch <= 0) return '';
    final now = DateTime.now();
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return '$h:$m';
    }
    return '${t.day}/${t.month}';
  }
}

/// Avatar with optional account-colored ring (not the contact name).
class _AccountAvatar extends ConsumerWidget {
  const _AccountAvatar({
    required this.chat,
    required this.chatKey,
    required this.title,
    required this.accent,
    required this.ring,
    required this.showPresence,
  });

  final Conversation chat;
  final String chatKey;
  final String title;
  final Color accent;
  final bool ring;
  final bool showPresence;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Groups use the same widget: XEP-0084 when present, else vCard PHOTO
    // (Conversations room avatars), else coloured initial. Presence dots are
    // 1:1 only (Telegram DialogCell; MUC uses occupant lists instead).
    final presence = !showPresence
        ? null
        : ref.watch(contactPresenceProvider(chatKey)).value?.show;
    final child = ContactAvatar(
      jid: chat.id,
      chatKey: chatKey,
      title: title,
      hero: true,
      showPresence: showPresence,
      presence: presence,
    );
    return accountAvatarRing(show: ring, accent: accent, child: child);
  }
}

/// One of the small icons before the title.
class _Flag extends StatelessWidget {
  const _Flag({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Icon(icon, size: 12, color: color),
    );
  }
}

/// The unread count badge.
///
/// Muted conversations draw it hollow rather than filled. The count is still
/// true — there really are unread messages — but a solid badge is a promise to
/// interrupt, and muting is the user declining that promise. Hiding the number
/// altogether would be worse: the user could not tell "read" from "ignored".
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, required this.count, required this.muted});

  final int count;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final accent = context.appColors.accent;
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: muted ? Colors.transparent : accent,
        borderRadius: BorderRadius.circular(10),
        border: muted ? Border.all(color: accent) : null,
      ),
      child: Text(
        // Capped: a four-figure badge needs a much wider pill and the exact
        // number is not what the user is looking at.
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: AppDimens.timeFontSize,
          fontWeight: FontWeight.w700,
          color: muted ? accent : Colors.white,
        ),
      ),
    );
  }
}

/// Telegram `DialogCell` mention pill: a filled `@` next to the unread count.
class MentionBadge extends StatelessWidget {
  const MentionBadge({super.key, required this.muted});

  final bool muted;

  @override
  Widget build(BuildContext context) {
    final accent = context.appColors.accent;
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: muted ? Colors.transparent : accent,
        shape: BoxShape.circle,
        border: muted ? Border.all(color: accent) : null,
      ),
      child: Text(
        '@',
        style: TextStyle(
          fontSize: AppDimens.timeFontSize,
          fontWeight: FontWeight.w800,
          color: muted ? accent : Colors.white,
          height: 1,
        ),
      ),
    );
  }
}
