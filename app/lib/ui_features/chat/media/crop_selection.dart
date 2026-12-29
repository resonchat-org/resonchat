// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show DragStartBehavior, PanGestureRecognizer, DeviceGestureSettings;

import 'package:material_ui/material_ui.dart';

/// The parent owns the pending selection in normalized image coordinates.
class CropSelection extends StatefulWidget {
  const CropSelection({
    super.key,
    required this.selection,
    required this.onChanged,
  });
  final Rect selection;
  final ValueChanged<Rect> onChanged;

  static const full = Rect.fromLTWH(0, 0, 1, 1);

  @override
  State<CropSelection> createState() => _CropSelectionState();
}

class _CropSelectionState extends State<CropSelection> {
  late Rect start;
  late Offset origin;
  late int horizontal, vertical;

  void _start(DragStartDetails details) {
    final size = context.size!;
    origin = details.localPosition;
    start = widget.selection;
    final bounds = _bounds(start, size);
    int edge(double position, double low, double high) {
      final reach = math.min(kMinInteractiveDimension / 2, (high - low) / 3);
      if ((position - low).abs() <= reach) return -1;
      if ((position - high).abs() <= reach) return 1;
      return 0;
    }

    horizontal = edge(origin.dx, bounds.left, bounds.right);
    vertical = edge(origin.dy, bounds.top, bounds.bottom);
  }

  void _update(DragUpdateDetails details) {
    final size = context.size!;
    final delta = details.localPosition - origin;
    final dx = delta.dx / size.width, dy = delta.dy / size.height;
    if (horizontal == 0 && vertical == 0) {
      if (!_bounds(start, size).contains(origin)) return;
      widget.onChanged(
        start.shift(
          Offset(
            dx.clamp(-start.left, 1 - start.right),
            dy.clamp(-start.top, 1 - start.bottom),
          ),
        ),
      );
      return;
    }
    final minWidth = math.min(
      start.width,
      kMinInteractiveDimension / size.width,
    );
    final minHeight = math.min(
      start.height,
      kMinInteractiveDimension / size.height,
    );
    widget.onChanged(
      Rect.fromLTRB(
        horizontal < 0
            ? (start.left + dx).clamp(0, start.right - minWidth)
            : start.left,
        vertical < 0
            ? (start.top + dy).clamp(0, start.bottom - minHeight)
            : start.top,
        horizontal > 0
            ? (start.right + dx).clamp(start.left + minWidth, 1)
            : start.right,
        vertical > 0
            ? (start.bottom + dy).clamp(start.top + minHeight, 1)
            : start.bottom,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    behavior: HitTestBehavior.opaque,
    gestures: {
      // Claim drags on the image before the enclosing sheet can scroll.
      PanGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
            PanGestureRecognizer.new,
            (pan) => pan
              ..gestureSettings = const DeviceGestureSettings(touchSlop: 0)
              ..dragStartBehavior = DragStartBehavior.down
              ..onStart = _start
              ..onUpdate = _update,
          ),
    },
    child: CustomPaint(painter: _Frame(widget.selection)),
  );
}

Rect _bounds(Rect rect, Size size) => Rect.fromLTRB(
  rect.left * size.width,
  rect.top * size.height,
  rect.right * size.width,
  rect.bottom * size.height,
);

class _Frame extends CustomPainter {
  const _Frame(this.selection);
  final Rect selection;

  @override
  bool shouldRepaint(_Frame old) => old.selection != selection;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = _bounds(selection, size);
    canvas.clipRect(Offset.zero & size);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(rect),
      Paint()..color = Colors.black54,
    );
    final paint = Paint()..style = PaintingStyle.stroke;
    final handles = Path();
    final length = math.min(16.0, rect.shortestSide / 3);
    for (final corner in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight,
    ]) {
      handles
        ..moveTo(
          corner.dx + (corner.dx == rect.left ? length : -length),
          corner.dy,
        )
        ..lineTo(corner.dx, corner.dy)
        ..lineTo(
          corner.dx,
          corner.dy + (corner.dy == rect.top ? length : -length),
        );
    }
    // Outline the frame so it remains visible on both light and dark photos.
    for (final outline in [true, false]) {
      paint.color = outline ? Colors.black54 : Colors.white;
      canvas.drawRect(rect, paint..strokeWidth = outline ? 4 : 2);
      canvas.drawPath(handles, paint..strokeWidth = outline ? 10 : 7);
    }
  }
}
