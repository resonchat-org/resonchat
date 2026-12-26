// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/windows/context_menu.dart';

/// Only claim mouse drags and right-clicks on selected text. SelectionArea
/// would also take the bubble's double-tap, long-press and context menu.
class MessageTextSelection extends StatefulWidget {
  const MessageTextSelection({super.key, required this.child});

  final Widget child;

  @override
  State<MessageTextSelection> createState() => _MessageTextSelectionState();
}

class _MessageTextSelectionState extends State<MessageTextSelection> {
  final _selection = StaticSelectionContainerDelegate();
  bool _selected = false;

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  void _clear() {
    _selection.dispatchSelectionEvent(const ClearSelectionEvent());
    if (_selected) setState(() => _selected = false);
  }

  Future<void> _showCopy(TapUpDetails details) async {
    final text = _selection.getSelectedContent()?.plainText;
    if (text == null || text.isEmpty) return;
    final copy = await showAppContextMenuAt<bool>(
      context,
      globalPosition: details.globalPosition,
      entries: [
        AppMenuEntry(
          value: true,
          label: MaterialLocalizations.of(context).copyButtonLabel,
          icon: Icons.copy,
        ),
      ],
    );
    if (copy == true) {
      if (mounted) _clear();
      // softBreakLongRuns adds invisible wrap opportunities to long tokens.
      await Clipboard.setData(
        ClipboardData(text: text.replaceAll('\u200B', '')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return TapRegion(
      onTapOutside: _selected ? (_) => _clear() : null,
      child: Listener(
        onPointerDown: (event) {
          if (_selected && event.buttons == kPrimaryButton) _clear();
        },
        child: GestureDetector(
          supportedDevices: const {PointerDeviceKind.mouse},
          dragStartBehavior: DragStartBehavior.down,
          onPanStart: (details) {
            _selection.dispatchSelectionEvent(
              SelectionEdgeUpdateEvent.forStart(
                globalPosition: details.globalPosition,
              ),
            );
          },
          onPanUpdate: (details) {
            _selection.dispatchSelectionEvent(
              SelectionEdgeUpdateEvent.forEnd(
                globalPosition: details.globalPosition,
              ),
            );
          },
          onPanEnd: (_) {
            if (_selection.value.status == SelectionStatus.uncollapsed) {
              setState(() => _selected = true);
            }
          },
          onPanCancel: _clear,
          onSecondaryTapUp: _selected ? _showCopy : null,
          child: SelectionContainer(delegate: _selection, child: widget.child),
        ),
      ),
    );
  }
}
