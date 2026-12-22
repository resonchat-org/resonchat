// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';

/// Keep the transcript mounted when the panel changes between docked and overlay.
class DesktopChatFrame extends StatelessWidget {
  const DesktopChatFrame({
    super.key,
    required this.child,
    required this.panel,
    required this.onSearch,
    required this.onClosePanel,
    required this.onFocusInput,
  });

  final Widget child;
  final Widget? panel;
  final VoidCallback onSearch;
  final VoidCallback onClosePanel;
  final VoidCallback onFocusInput;

  @override
  Widget build(BuildContext context) {
    final meta = Theme.of(context).platform == TargetPlatform.macOS;
    return LayoutBuilder(
      builder: (context, box) {
        final docked = box.maxWidth >= 760;
        final width = box.maxWidth.clamp(0.0, 332.0);
        return CallbackShortcuts(
          bindings: {
            SingleActivator(
              LogicalKeyboardKey.keyF,
              control: !meta,
              meta: meta,
            ): onSearch,
            SingleActivator(
              LogicalKeyboardKey.keyL,
              control: !meta,
              meta: meta,
            ): () {
              if (!docked && panel != null) onClosePanel();
              onFocusInput();
            },
          },
          child: Focus(
            autofocus: true,
            skipTraversal: true,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  end: docked && panel != null ? width : 0,
                  child: child,
                ),
                if (panel != null) ...[
                  if (!docked)
                    ModalBarrier(
                      color: Colors.black26,
                      onDismiss: onClosePanel,
                      semanticsLabel: context.l10n.close,
                    ),
                  PositionedDirectional(
                    key: const ValueKey('context-panel'),
                    top: 0,
                    bottom: 0,
                    end: 0,
                    width: width,
                    child: Material(
                      elevation: docked ? 1 : 8,
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(
                                  context.l10n.searchInChat,
                                  style: Theme.of(context).textTheme.titleSmall,
                                ),
                              ),
                              IconButton(
                                onPressed: onClosePanel,
                                tooltip: context.l10n.close,
                                icon: const Icon(Icons.close),
                              ),
                            ],
                          ),
                          Expanded(child: panel!),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
