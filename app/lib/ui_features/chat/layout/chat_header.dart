// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/chat_avatar.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/chat/matrix/polls_page.dart';
import 'package:resonchat/ui_features/chat/message/message_security.dart';
import 'package:resonchat/ui_features/contacts/last_seen.dart';
import 'package:resonchat/ui_features/security/xmpp/track_dialogs.dart';

/// Bulk actions replace the usual toolbar while messages are selected.
typedef ChatSelectionActions = ({
  int count,
  VoidCallback clear,
  VoidCallback copy,
  ValueChanged<BuildContext> forward,
  VoidCallback retract,
});

class ChatHeader extends ConsumerWidget {
  const ChatHeader({
    super.key,
    required this.chat,
    required this.title,
    required this.compact,
    required this.toolbarHeight,
    required this.onProfile,
    required this.onSearch,
    required this.onPinned,
    this.onShowTranslationBar,
    this.membersToggle,
    this.selection,
  });

  final ChatRef chat;
  final String title;
  final bool compact;
  final double toolbarHeight;
  final Future<void> Function() onProfile;
  final Future<void> Function() onSearch;
  final Future<void> Function() onPinned;
  final Future<void> Function()? onShowTranslationBar;
  final Widget? membersToggle;
  final ChatSelectionActions? selection;

  /// AppBar subtitle: typing, or presence plus last-seen when every resource
  /// is idle (XEP-0319).
  String _peerStatusSubtitle(
    BuildContext context,
    String name,
    TypingState peerTyping, {
    required String status,
  }) {
    final l10n = context.l10n;
    return switch (peerTyping) {
      TypingState.composing => l10n.contactIsTyping(name),
      TypingState.paused => l10n.contactStoppedTyping(name),
      TypingState.inactive => status,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final vm = ref.watch(chatViewModelProvider(chat.key).notifier);
    final desktop = AppLayout.isDesktop;
    final selection = this.selection;
    final ui = ref.watch(chatViewModelProvider(chat.key));
    final peerTyping =
        ref.watch(contactTypingProvider(chat.key)).value ??
        TypingState.inactive;
    final presence = ui.isGroup
        ? null
        : ref.watch(contactPresenceProvider(chat.key)).value;
    final track = ref.watch(
      conversationEncryptionProvider((
        chat.key,
        !ui.isGroup || ui.mucEncryptable,
      )),
    );
    final encryption = track ?? EncryptionScheme.plaintext;
    final tools = [
      if (!desktop) (Icons.search, l10n.searchInChat, onSearch),
      if (vm.isMatrix)
        (
          Icons.poll_outlined,
          l10n.pollList,
          () => openPolls(context, chat.key),
        ),
      (Icons.push_pin_outlined, l10n.pinnedMessages, onPinned),
      if (onShowTranslationBar case final show?)
        (Icons.translate, l10n.showTranslationBar, show),
    ];
    final subtitle = ui.needsRoomJoin
        ? (ui.joiningRoom ? l10n.joining : l10n.notJoined)
        : ui.isGroup
        ? (peerTyping == TypingState.composing
              ? l10n.typingIndicator
              : ui.room?.subtitle(l10n) ?? l10n.joining)
        : _peerStatusSubtitle(
            context,
            title,
            peerTyping,
            status: contactStatus(
              l10n,
              presence,
              fallback: vm.isMatrix ? ui.room?.subtitle(l10n) : null,
            ),
          );
    Widget headerAvatar(double radius) => AccountRing(
      accountId: chat.accountId,
      child: ChatAvatar(
        chat,
        isGroup: ui.isGroup,
        title: title,
        radius: radius,
        hero: !desktop,
        showPresence: !ui.isGroup,
        presence: presence?.show,
      ),
    );

    Widget mobileHeader() {
      final glassFill = chatBarGlassFill(scheme);
      final callEntry = ref.watch(callEntryProvider(chat));
      final headerHeight = (toolbarHeight - 12).clamp(46.0, 64.0);
      const buttonSize = 44.0;
      const edgeInset = 8.0;
      Widget headerButton({
        required IconData icon,
        required String tooltip,
        required VoidCallback onPressed,
      }) => SizedBox.square(
        dimension: buttonSize,
        child: GlassPanel(
          radius: buttonSize / 2,
          fill: glassFill,
          child: IconButton(
            padding: EdgeInsets.zero,
            icon: Icon(icon, size: 22),
            tooltip: tooltip,
            onPressed: onPressed,
          ),
        ),
      );

      final entries = <({IconData icon, String label, VoidCallback run})>[
        if (callEntry != null)
          (
            icon: callEntry.active
                ? Icons.phone_in_talk
                : ui.isGroup
                ? Icons.groups_outlined
                : Icons.call_outlined,
            label: callEntry.label(l10n, group: ui.isGroup),
            run: () => unawaited(callEntry.dial(context, group: ui.isGroup)),
          ),
        if (vm.xmpp == null || !ui.isGroup || ui.mucEncryptable)
          (
            icon: encryption.icon,
            label: track?.label ?? l10n.encryption,
            run: () {
              if (vm.xmpp == null) {
                unawaited(onProfile());
              } else {
                unawaited(
                  showTrackPicker(context, ref, chat.key, isGroup: ui.isGroup),
                );
              }
            },
          ),
        for (final (icon, label, run) in tools)
          (icon: icon, label: label, run: run),
        (icon: Icons.info_outline, label: l10n.details, run: onProfile),
      ];
      return AppBar(
        toolbarHeight: toolbarHeight,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        automaticallyImplyLeading: false,
        leadingWidth: edgeInset + buttonSize,
        leading: AppLayout.of(context).split
            ? null
            : Padding(
                padding: const EdgeInsetsDirectional.only(start: edgeInset),
                child: Center(
                  child: headerButton(
                    icon: Icons.arrow_back,
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
        centerTitle: true,
        titleSpacing: 6,
        title: GlassPanel(
          radius: 24,
          fill: glassFill,
          child: InkWell(
            onTap: () => unawaited(onProfile()),
            child: SizedBox(
              height: headerHeight,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 12, 0),
                child: Row(
                  children: [
                    headerAvatar(20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.12,
                              color: scheme.onSurface,
                            ),
                          ),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w400,
                              height: 1.15,
                              color: scheme.onSurfaceVariant,
                              fontStyle: peerTyping != TypingState.inactive
                                  ? FontStyle.italic
                                  : FontStyle.normal,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        actionsPadding: const EdgeInsetsDirectional.only(end: edgeInset),
        actions: [
          Builder(
            builder: (anchorContext) => headerButton(
              icon: Icons.more_vert,
              tooltip: MaterialLocalizations.of(context).showMenuTooltip,
              onPressed: () async {
                final trigger = anchorContext.findRenderObject() as RenderBox?;
                final overlay =
                    Overlay.of(context).context.findRenderObject()
                        as RenderBox?;
                if (trigger == null || overlay == null) return;
                final anchor = Rect.fromPoints(
                  trigger.localToGlobal(Offset.zero, ancestor: overlay),
                  trigger.localToGlobal(
                    trigger.size.bottomRight(Offset.zero),
                    ancestor: overlay,
                  ),
                );
                final picked = await showAppContextMenu<VoidCallback>(
                  context,
                  anchor: anchor,
                  semanticLabel: l10n.details,
                  entries: [
                    for (final entry in entries)
                      AppMenuEntry<VoidCallback>(
                        value: entry.run,
                        label: entry.label,
                        icon: entry.icon,
                      ),
                  ],
                  overlayFromTop: true,
                );
                picked?.call();
              },
            ),
          ),
        ],
      );
    }

    if (!desktop && selection == null) return mobileHeader();
    return AppBar(
      toolbarHeight: toolbarHeight,
      backgroundColor: desktop ? scheme.surface : null,
      foregroundColor: desktop ? scheme.onSurface : null,
      titleTextStyle: desktop
          ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)
          : null,
      actionsIconTheme: desktop
          ? IconThemeData(size: 20, color: scheme.onSurfaceVariant)
          : null,
      // Embedded panes are rounded cards now; a title flush with the
      // card's corner clipped the 40 dp avatar at the top-left arc.
      // The mobile route keeps its edge-to-edge title.
      titleSpacing: selection != null ? null : (desktop ? 12 : 0),
      automaticallyImplyLeading: !desktop && selection == null,
      leading: selection != null
          ? IconButton(
              icon: const Icon(Icons.close),
              tooltip: l10n.cancel,
              onPressed: selection.clear,
            )
          : null,
      // Telegram createActionMode: count title + bulk actions.
      title: selection != null
          ? Text(l10n.selectedCount(selection.count))
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(onProfile()),
              child: Row(
                children: [
                  headerAvatar(desktop ? 16 : AppDimens.avatarChat / 2),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w400,
                            color: scheme.onSurfaceVariant,
                            fontStyle: peerTyping != TypingState.inactive
                                ? FontStyle.italic
                                : FontStyle.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      actions: selection != null
          ? [
              IconButton(
                icon: const Icon(Icons.copy),
                tooltip: l10n.copyText,
                onPressed: selection.copy,
              ),
              Builder(
                builder: (anchor) => IconButton(
                  icon: const Icon(Icons.forward),
                  tooltip: l10n.forward,
                  onPressed: () => selection.forward(anchor),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.undo),
                tooltip: l10n.retractMine,
                onPressed: selection.retract,
              ),
            ]
          : [
              if (!ui.isGroup || vm.xmpp == null)
                CallButton(chat, group: ui.isGroup),
              if (vm.xmpp == null || !ui.isGroup || ui.mucEncryptable)
                EncBadge(
                  compact: compact,
                  label: track?.label ?? '',
                  icon: encryption.icon,
                  locked: encryption.enabled,
                  onTap: vm.xmpp == null
                      ? null
                      : () => showTrackPicker(
                          context,
                          ref,
                          chat.key,
                          isGroup: ui.isGroup,
                        ),
                ),
              if (desktop)
                IconButton(
                  tooltip: l10n.searchInChat,
                  icon: const Icon(Icons.search),
                  onPressed: onSearch,
                ),
              if (!compact)
                for (final (icon, label, run) in tools)
                  IconButton(icon: Icon(icon), tooltip: label, onPressed: run),
              ?membersToggle,
              if (compact)
                PopupMenuButton<VoidCallback>(
                  icon: const Icon(Icons.more_vert),
                  onSelected: (action) => action(),
                  itemBuilder: (context) => [
                    for (final (icon, label, run) in [
                      ...tools,
                      (Icons.info_outline, l10n.details, onProfile),
                    ])
                      PopupMenuItem(
                        value: run,
                        child: Row(
                          children: [
                            Icon(icon),
                            const SizedBox(width: 12),
                            Flexible(child: Text(label)),
                          ],
                        ),
                      ),
                  ],
                )
              else
                IconButton(
                  icon: const Icon(Icons.more_vert),
                  tooltip: l10n.details,
                  onPressed: onProfile,
                ),
            ],
    );
  }
}
