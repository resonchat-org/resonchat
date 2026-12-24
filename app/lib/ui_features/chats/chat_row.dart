// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// One row of the chat list. The shared layout lives in [DialogCell]; this
// file adds the conversation's encryption track, unread count, and flags.
//
// Trailing swipe follows Telegram DialogsActivity.SwipeController: reveal an
// action pane (flutter_slidable), then tap — never fire on release alone.

import 'dart:async';

import 'package:flutter/services.dart';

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
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';
import 'package:resonchat/ui_features/chats/swipe_action.dart';
import 'package:resonchat/ui_features/dialog_cell.dart';

class ChatRow extends ConsumerWidget {
  const ChatRow({
    super.key,
    required this.entry,
    required this.onOpen,
    this.showAccountChrome = true,
    this.selected = false,
    this.selectionMode = false,
    this.onLongPress,
    this.onToggleSelected,
    this.onSelect,
    this.onSelectionMenu,
  });

  final AccountChat entry;
  final VoidCallback onOpen;

  /// Account halo and via label when the list mixes more than one account.
  final bool showAccountChrome;

  /// Column-mode highlight for the open conversation, or the row's check state
  /// while [selectionMode] is active.
  final bool selected;

  /// Nagram/Telegram dialog action mode: tapping toggles selection instead of
  /// opening the chat, and the swipe pane is disabled.
  final bool selectionMode;
  final VoidCallback? onLongPress;
  final VoidCallback? onToggleSelected;

  /// Desktop right-click "Select" in the normal single-chat menu.
  final VoidCallback? onSelect;

  /// Desktop right-click while selection mode is active: Telegram opens the
  /// bulk selection menu instead of changing the check state.
  final void Function(Offset globalPosition)? onSelectionMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
    final hasUnread = chat.hasUnread;

    // Mouse menus, swipe and the mobile long-press sheet share labels,
    // availability and handlers.
    final actions = <_ChatRowAction>[
      if (chat.archived)
        _ChatRowAction(
          kind: ChatSwipeAction.archive,
          label: l10n.unarchive,
          icon: Icons.unarchive_outlined,
          color: scheme.primary,
          background: scheme.primary,
          foreground: scheme.onPrimary,
          run: (ctx) => _apply(ctx, (service) => service.restore(chat.id)),
        )
      else ...[
        _ChatRowAction(
          kind: ChatSwipeAction.pin,
          label: chat.pinned ? l10n.unpin : l10n.pin,
          icon: chat.pinned ? Icons.push_pin_outlined : Icons.push_pin,
          color: scheme.primary,
          background: scheme.secondaryContainer,
          foreground: scheme.onSecondaryContainer,
          run: (ctx) =>
              _apply(ctx, (service) => service.pin(chat.id, !chat.pinned)),
        ),
        _ChatRowAction(
          kind: ChatSwipeAction.mute,
          label: fullyMuted ? l10n.unmute : l10n.mute,
          icon: fullyMuted ? Icons.notifications_none : Icons.notifications_off,
          color: scheme.onSurfaceVariant,
          background: scheme.surfaceContainerHighest,
          foreground: scheme.onSurfaceVariant,
          run: (ctx) => _apply(
            ctx,
            (service) => service.setNotifyMode(
              chat.id,
              fullyMuted ? ChatNotifyMode.all : ChatNotifyMode.never,
            ),
          ),
        ),
        _ChatRowAction(
          kind: ChatSwipeAction.read,
          label: hasUnread ? l10n.markRead : l10n.markUnread,
          icon: hasUnread
              ? Icons.mark_chat_read_outlined
              : Icons.mark_chat_unread_outlined,
          color: scheme.onSurfaceVariant,
          background: scheme.tertiaryContainer,
          foreground: scheme.onTertiaryContainer,
          run: (ctx) =>
              _apply(ctx, (service) => service.setUnread(chat.id, !hasUnread)),
        ),
        _ChatRowAction(
          kind: ChatSwipeAction.archive,
          label: l10n.archive,
          icon: Icons.archive_outlined,
          color: scheme.primary,
          background: scheme.primary,
          foreground: scheme.onPrimary,
          run: (ctx) => _apply(
            ctx,
            (service) => service.archive(chat.id),
            undoArchive: true,
          ),
        ),
      ],
    ];
    final desktop = AppLayout.of(context) == AppLayout.desktop;

    final row = DialogCell(
      onTap: selectionMode ? (onToggleSelected ?? onOpen) : onOpen,
      onLongPress: selectionMode
          ? null
          : desktop
          ? null
          : () {
              if (onLongPress != null) {
                onLongPress!();
                return;
              }
              unawaited(HapticFeedback.mediumImpact());
              unawaited(_showActionSheet(context, title, actions));
            },
      selected: selected,
      trailing: selectionMode
          ? Icon(
              selected ? Icons.check_circle : Icons.circle_outlined,
              size: 22,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            )
          : null,
      leading: _AccountAvatar(
        chat: chat,
        chatKey: chatKey,
        title: title,
        accent: accent,
        ring: multi && showAccountChrome,
        showPresence: !chat.isGroup,
      ),
      title: title,
      titleWeight: hasUnread && !silenced ? FontWeight.w700 : FontWeight.w500,
      titleLeading: [
        if (ongoing)
          Tooltip(
            message: l10n.callOngoing,
            child: _Flag(icon: Icons.phone_in_talk, color: scheme.primary),
          ),
        if (chat.pinned)
          _Flag(icon: Icons.push_pin, color: scheme.onSurfaceVariant),
        if (silenced)
          _Flag(
            icon: notifyModeIcon(notifyMode),
            color: scheme.onSurfaceVariant,
          ),
        if (locked) _Flag(icon: Icons.lock, color: scheme.primary),
      ],
      titleTrailing: Text(
        _timeOf(chat.lastActivity),
        style: theme.textTheme.labelSmall?.copyWith(
          color: hasUnread && !silenced
              ? scheme.primary
              : scheme.onSurfaceVariant,
          fontWeight: hasUnread && !silenced ? FontWeight.w600 : null,
        ),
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
              style: theme.textTheme.labelSmall?.copyWith(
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
                  layoutBuilder: switcherLayout(
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  child: ColoredEmojiText(
                    typing ? l10n.typingIndicator : (preview.value ?? ''),
                    key: ValueKey(typing ? 'typing' : (preview.value ?? '')),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: typing ? scheme.primary : scheme.onSurfaceVariant,
                      fontWeight: typing ? FontWeight.w600 : null,
                    ),
                  ),
                ),
              ),
              if (locked)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 4),
                  child: Text(
                    track!.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              _UnreadIndicators(chat: chat, muted: silenced),
            ],
          ),
        ],
      ),
    );
    if (desktop) {
      return GestureDetector(
        onSecondaryTapUp: (event) async {
          if (selectionMode) {
            onSelectionMenu?.call(event.globalPosition);
            return;
          }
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
                  height: 40,
                  child: Row(
                    children: [
                      Icon(action.icon, size: 18, color: action.color),
                      const SizedBox(width: 12),
                      Flexible(child: Text(action.label)),
                    ],
                  ),
                ),
              if (onSelect != null) ...const [PopupMenuDivider()],
              if (onSelect != null)
                PopupMenuItem(
                  value: actions.length,
                  height: 40,
                  child: Row(
                    children: [
                      Icon(
                        Icons.checklist,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: Text(l10n.select)),
                    ],
                  ),
                ),
            ],
          );
          if (index == null || !context.mounted) return;
          if (index == actions.length) {
            onSelect?.call();
          } else {
            actions[index].run(context);
          }
        },
        child: row,
      );
    }

    final preferred =
        ref.watch(chatSwipeActionProvider).value ?? ChatSwipeAction.archive;
    final swipeKind = chat.archived ? ChatSwipeAction.archive : preferred;
    final swipeAction = actions.firstWhere(
      (action) => action.kind == swipeKind,
      orElse: () => actions.first,
    );
    return Slidable(
      key: ValueKey(
        chat.archived ? 'archived-row-$chatKey' : 'chat-row-$chatKey',
      ),
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: .32,
        children: [
          SlidableAction(
            onPressed: swipeAction.run,
            backgroundColor: swipeAction.background,
            foregroundColor: swipeAction.foreground,
            icon: swipeAction.icon,
            label: swipeAction.label,
          ),
        ],
      ),
      child: row,
    );
  }

  Future<void> _showActionSheet(
    BuildContext context,
    String title,
    List<_ChatRowAction> actions,
  ) async {
    final index = await showAdaptivePanel<int>(
      context: context,
      title: title,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (index, action) in actions.indexed)
            ListTile(
              leading: Icon(action.icon, color: action.color),
              title: Text(action.label),
              onTap: () => Navigator.pop(sheetContext, index),
            ),
        ],
      ),
    );
    if (index == null || !context.mounted) return;
    actions[index].run(context);
  }

  Future<void> _apply(
    BuildContext context,
    Future<void> Function(ConversationService) action, {
    bool undoArchive = false,
  }) async {
    // Archiving removes the row. The owning messenger can still show Undo.
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    Future<bool> run(Future<void> Function(ConversationService) change) async {
      final service = accountHub.session(entry.account.id)?.conversations;
      try {
        if (service != null) {
          await change(service);
          return true;
        }
      } catch (_) {
        // The session may have closed while a menu was open.
      }
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              service == null ? l.noAccountReady : l.operationFailed,
            ),
          ),
        );
      }
      return false;
    }

    if (!await run(action) || !undoArchive || !messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(l.chatArchived),
        action: SnackBarAction(
          label: l.undo,
          onPressed: () => run((service) => service.restore(entry.chat.id)),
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

class _ChatRowAction {
  const _ChatRowAction({
    required this.kind,
    required this.label,
    required this.icon,
    required this.color,
    required this.background,
    required this.foreground,
    required this.run,
  });

  final ChatSwipeAction kind;
  final String label;
  final IconData icon;
  final Color color;
  final Color background;
  final Color foreground;
  final ValueChanged<BuildContext> run;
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

/// Keep badges on the preview line so flags and time leave room for the name.
class _UnreadIndicators extends StatelessWidget {
  const _UnreadIndicators({required this.chat, required this.muted});

  final Conversation chat;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final count = chat.unreadCount;
    final mentioned = chat.unreadMentions > 0;
    Widget badge(String label) => Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: ShapeDecoration(
        color: muted ? colors.surfaceContainerHighest : colors.primary,
        shape: const StadiumBorder(),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w700,
            height: 1,
            color: muted ? colors.onSurfaceVariant : colors.onPrimary,
          ),
        ),
      ),
    );

    return AnimatedSwitcher(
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
      child: !chat.hasUnread
          ? const SizedBox.shrink()
          : Padding(
              key: ValueKey((mentioned, count)),
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (mentioned) badge('@'),
                  if (count > 0) badge(count > 99 ? '99+' : '$count'),
                ],
              ),
            ),
    );
  }
}
