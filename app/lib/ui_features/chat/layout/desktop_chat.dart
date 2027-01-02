// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/room/invite_member_sheet.dart';

/// Chat shortcuts apply only while focus is in the conversation.
class DesktopChatFrame extends StatelessWidget {
  const DesktopChatFrame({
    super.key,
    required this.child,
    required this.onSearch,
    required this.onFocusInput,
    this.onEscape,
    this.onCopy,
    this.onDelete,
  });

  final Widget child;
  final VoidCallback onSearch;
  final VoidCallback onFocusInput;

  /// Selection-mode shortcuts mirror Telegram Desktop's message list:
  /// Escape clears, Ctrl+C copies selected messages, Delete retracts them.
  final VoidCallback? onEscape;
  final VoidCallback? onCopy;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final meta = Theme.of(context).platform == TargetPlatform.macOS;
    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.keyF, control: !meta, meta: meta):
            onSearch,
        SingleActivator(LogicalKeyboardKey.keyL, control: !meta, meta: meta):
            onFocusInput,
        const SingleActivator(LogicalKeyboardKey.escape): ?onEscape,
        SingleActivator(LogicalKeyboardKey.keyC, control: !meta, meta: meta):
            ?onCopy,
        const SingleActivator(LogicalKeyboardKey.delete): ?onDelete,
        const SingleActivator(LogicalKeyboardKey.backspace): ?onDelete,
      },
      child: Focus(autofocus: true, skipTraversal: true, child: child),
    );
  }
}

// Keep each account's room layout for the lifetime of the app's ProviderScope.
// Temporary folding at narrow widths never changes this state.
typedef _PanelLayout = ({bool open, double? width});
final _panels =
    NotifierProvider.family<_PanelController, _PanelLayout, ChatRef>(
      _PanelController.new,
    );

class _PanelController extends Notifier<_PanelLayout> {
  _PanelController(ChatRef _);
  @override
  _PanelLayout build() => (open: true, width: null);

  void toggle() => state = (open: !state.open, width: state.width);
  void resize(double? width) => state = (open: state.open, width: width);
}

/// Measure the space left by the resizable conversation list. The first
/// child stays mounted while the roster opens, closes or temporarily folds.
class DesktopChatColumns extends ConsumerWidget {
  const DesktopChatColumns({
    super.key,
    required this.chat,
    required this.conversation,
    this.members,
    this.invite,
  });
  final ChatRef chat;
  final Widget Function(Widget? toggle) conversation;
  final Widget? members;
  final RoomInvite? invite;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final panel = _panels(chat);
    final layout = members == null ? null : ref.watch(panel);
    void toggle() => ref.read(panel.notifier).toggle();
    return LayoutBuilder(
      builder: (context, box) {
        const minConversation = 480.0;
        const minPanel = 228.0;
        final initial = (box.maxWidth * .28).clamp(minPanel, 292.0);
        final availableWidth = box.maxWidth - minConversation;
        final maxPanel = availableWidth.clamp(minPanel, 420.0);
        final width = (layout?.width ?? initial).clamp(minPanel, maxPanel);
        final available = layout != null && availableWidth >= minPanel;
        final visible = available && layout.open;
        final colors = Theme.of(context).colorScheme;
        final l = context.l10n;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: conversation(
                available
                    ? IconButton(
                        tooltip: visible ? l.hideMembers : l.showMembers,
                        padding: const EdgeInsets.all(4),
                        icon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.group_outlined),
                            Icon(
                              visible
                                  ? Icons.chevron_right
                                  : Icons.chevron_left,
                            ),
                          ],
                        ),
                        onPressed: toggle,
                      )
                    : null,
              ),
            ),
            if (visible)
              SizedBox(
                width: width,
                child: WorkspacePane(
                  divider: WorkspaceDivider(
                    key: const ValueKey('members-divider'),
                    onReset: () => ref.read(panel.notifier).resize(null),
                    onDrag: (delta) {
                      final controller = ref.read(panel.notifier);
                      final current = (ref.read(panel).width ?? initial).clamp(
                        minPanel,
                        maxPanel,
                      );
                      controller.resize(
                        (current - delta).clamp(minPanel, maxPanel),
                      );
                    },
                  ),
                  child: Material(
                    color: colors.surfaceContainerLow,
                    child: Column(
                      children: [
                        SizedBox(
                          height: AppDimens.chatToolbarHeight(context),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 16,
                              end: 8,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l.members,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (invite case final open?)
                                  IconButton(
                                    tooltip: l.inviteMember,
                                    icon: const Icon(Icons.person_add_outlined),
                                    onPressed: () => open(context),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(child: members!),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
