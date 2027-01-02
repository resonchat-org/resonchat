// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Flutter Linux only positions the IME while composing. Wayland needs the
/// insertion point *before* the first preedit, even for an empty field.
class WaylandIme {
  static const _channel = BasicMessageChannel<Object?>(
    'org.resonchat.resonchat/wayland_ime',
    StandardMessageCodec(),
  );

  bool _disposed = false;
  int _generation = 0;
  Int32List? _last;

  Future<void> start() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) return;
    // An empty message clears the previous caret, including on hot restart.
    // Only the Wayland runner registers this channel.
    if (await _channel.send(Int32List(0)) != true || _disposed) return;
    FocusManager.instance.addListener(_focusChanged);
    _focusChanged();
  }

  void dispose() {
    _disposed = true;
    FocusManager.instance.removeListener(_focusChanged);
    _publish(null);
  }

  void _publish(Int32List? caret) {
    if (listEquals(_last, caret)) return;
    _last = caret;
    unawaited(_channel.send(caret ?? Int32List(0)));
  }

  void _focusChanged() {
    final generation = ++_generation;
    final editor = primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (editor == null || editor.widget.readOnly) {
      _publish(null);
      return;
    }
    final viewId = View.of(editor.context).viewId;

    // Like EditableText, observe completed frames only while focused. This
    // catches scrolling, window resizes and moving panels without requesting
    // frames or rebuilding widgets. Send only changes in GTK logical pixels.
    void sync(Duration _) {
      if (_disposed || generation != _generation || !editor.mounted) return;
      WidgetsBinding.instance.addPostFrameCallback(sync);
      final render = editor.renderEditable;
      final selection = render.selection;
      if (!render.attached ||
          !render.hasSize ||
          selection == null ||
          !selection.isValid ||
          editor.widget.readOnly) {
        _publish(null);
        return;
      }
      final position = selection.isCollapsed
          ? selection.extent
          : TextPosition(offset: selection.start);
      final caret = MatrixUtils.transformRect(
        render.getTransformTo(null),
        render.getLocalRectForCaret(position),
      );
      if (!caret.isFinite || caret.isEmpty) return;
      _publish(
        Int32List.fromList([
          viewId,
          caret.left.round(),
          caret.top.round(),
          caret.width.ceil(),
          caret.height.ceil(),
        ]),
      );
    }

    WidgetsBinding.instance.addPostFrameCallback(sync);
  }
}
