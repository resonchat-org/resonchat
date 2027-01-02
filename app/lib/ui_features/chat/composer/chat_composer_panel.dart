// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_features/chat/actions/message_actions.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/timeline/thread_identicon.dart';

/// The page owns drafts and interaction state. This panel chooses the
/// visible composer and keeps the surrounding controls in a stable order.
class ChatComposerPanel extends StatelessWidget {
  const ChatComposerPanel({
    super.key,
    required this.desktop,
    required this.ui,
    required this.selectionMode,
    required this.onClearRecipient,
    this.onCancelKeyLookup,
    required this.onJoin,
    this.joinFailure,
    required this.thread,
    required this.reply,
    required this.editor,
    required this.input,
    required this.stickers,
    required this.stickersOpen,
  });

  final bool desktop;
  final ChatUiState ui;
  final bool selectionMode;
  final VoidCallback onClearRecipient;
  final VoidCallback? onCancelKeyLookup;
  final VoidCallback onJoin;
  final Object? joinFailure;
  final ({String id, bool locked, VoidCallback onTap, VoidCallback clear})?
  thread;
  final ReplyPreview? reply;
  final EditComposer? editor;
  final Widget input;
  final Widget stickers;
  final bool stickersOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final keyHint = switch (ui.sendPhase) {
      ComposerSendPhase.fetchingKeys => l10n.fetchingEncryptionKeys,
      ComposerSendPhase.stillFetchingKeys => l10n.stillFetchingEncryptionKeys,
      _ => null,
    };
    final locked = thread?.locked ?? false;
    final threadId = thread?.id ?? '';
    Widget animateComposerSize({required Widget child}) {
      final duration = motionDuration(context, kMotionBase);
      // A zero-duration AnimatedSize can request layout during its own layout.
      if (duration == Duration.zero) return child;
      return AnimatedSize(
        duration: duration,
        curve: kMotionBaseCurve,
        alignment: Alignment.bottomCenter,
        child: child,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: desktop
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.center,
      children: [
        // Editing replaces the input bar rather than sitting above it: two
        // text fields in one chat is ambiguous about which one a keystroke
        // goes to.
        MotionCollapse(
          visible: ui.mucPmNick != null,
          child: Material(
            color: scheme.secondaryContainer,
            child: ListTile(
              dense: true,
              leading: Icon(
                Icons.lock_outline,
                color: scheme.onSecondaryContainer,
                size: 20,
              ),
              title: Text(
                l10n.privateMessageTo(ui.mucPmNick ?? ''),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSecondaryContainer,
                ),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.close, size: 18),
                tooltip: l10n.cancel,
                onPressed: onClearRecipient,
              ),
            ),
          ),
        ),
        // Always visible when the feature is on so users can start a thread
        // (tap) without hunting for a menu.
        MotionCollapse(
          visible: thread != null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Row(
              children: [
                GestureDetector(
                  onTap: thread?.onTap,
                  onLongPress: thread?.clear,
                  child: threadId.isEmpty
                      ? Icon(
                          Icons.add_box_outlined,
                          size: 22,
                          color: scheme.primary,
                        )
                      : ThreadIdenticon(
                          threadId: threadId,
                          size: 22,
                          locked: locked,
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    locked
                        ? l10n.onlyThisThread
                        : (threadId.isEmpty
                              ? l10n.tapToStartThread
                              : l10n.longPressClearThread),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        MotionCollapse(
          visible: reply != null && editor == null,
          child: reply ?? const SizedBox.shrink(),
        ),
        MotionCollapse(
          visible: keyHint != null,
          child: Material(
            color: scheme.surfaceContainer,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
              child: Row(
                children: [
                  Icon(Icons.lock_outline, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        keyHint ?? '',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: onCancelKeyLookup,
                    child: Text(l10n.cancel),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Selection actions live in the AppBar (Telegram action mode).
        // The composer stays hidden so keystrokes cannot go to a draft
        // while the user is picking messages.
        animateComposerSize(
          child: selectionMode
              ? const SizedBox.shrink(key: ValueKey('selection-composer'))
              : ui.needsRoomJoin
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!ui.joiningRoom)
                        if (joinFailure case final failure?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              describeRoomJoinError(l10n, failure),
                              textAlign: TextAlign.center,
                            ),
                          ),
                      FilledButton(
                        onPressed: ui.joiningRoom ? null : onJoin,
                        child: Text(ui.joiningRoom ? l10n.joining : l10n.join),
                      ),
                    ],
                  ),
                )
              : editor ?? input,
        ),
        MotionCollapse(
          visible:
              stickersOpen &&
              !ui.needsRoomJoin &&
              !selectionMode &&
              editor == null,
          child: stickers,
        ),
      ],
    );
  }
}
