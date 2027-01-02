// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show DragStartBehavior, PanGestureRecognizer, DeviceGestureSettings;
import 'package:flutter/scheduler.dart' show Ticker;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_features/chat/media/photo_gesture.dart';

/// The parent owns the pending selection in normalized image coordinates.
class CropSelection extends StatefulWidget {
  const CropSelection({
    super.key,
    required this.selection,
    required this.onChanged,
    this.onReframe,
    this.viewport,
    this.rotating = false,
    this.lockAspect = false,
    this.onEnd,
  });
  final Rect selection;
  final ValueChanged<Rect> onChanged;

  /// In full-screen mode pan and pinch move the photo under the frame.
  /// Other editors keep dragging the selection over a stationary photo.
  final void Function(Rect start, Rect viewport)? onReframe;

  /// Visible canvas in image-local coordinates. Only full-screen handles
  /// continue expanding the selection while held against this boundary.
  final Rect? viewport;
  final bool rotating, lockAspect;
  final VoidCallback? onEnd;

  static const full = Rect.fromLTWH(0, 0, 1, 1);

  @override
  State<CropSelection> createState() => _CropSelectionState();
}

class _CropSelectionState extends State<CropSelection>
    with SingleTickerProviderStateMixin {
  late Rect start;
  late Offset origin;
  late Size _startSize;
  late int horizontal, vertical;
  bool _dragging = false;
  Ticker? _expansion;
  Duration _previous = Duration.zero;
  Offset _velocity = Offset.zero;

  @override
  void dispose() {
    _expansion?.dispose();
    super.dispose();
  }

  void _start(Offset point) {
    final size = _startSize = context.size!;
    origin = point;
    if (widget.onReframe != null) setState(() => _dragging = true);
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

  void _end() {
    _expansion?.stop();
    setState(() => _dragging = false);
    widget.onEnd?.call();
  }

  void _update(Offset point, {double? pinch}) {
    final size = _startSize;
    final delta = point - origin;
    final dx = delta.dx / size.width, dy = delta.dy / size.height;
    if (pinch != null) {
      final anchor = Offset(origin.dx / size.width, origin.dy / size.height);
      widget.onReframe!(
        start,
        _scaleAbout(anchor, 1 / pinch.clamp(.1, 10.0), pan: Offset(dx, dy)),
      );
      return;
    }
    if (horizontal == 0 && vertical == 0) {
      if (!_bounds(start, size).contains(origin)) return;
      if (widget.onReframe case final move?) {
        move(start, start.shift(Offset(-dx, -dy)));
        return;
      }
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
    if (widget.viewport != null) origin = point;
    _resize(delta);
  }

  void _resize(Offset delta, {bool automatic = false}) {
    final size = context.size!;
    final next = _resized(size, delta.dx / size.width, delta.dy / size.height);
    final viewport = widget.viewport;
    if (viewport != null) {
      if (next == start) {
        _expansion?.stop();
        return;
      }
      if (!automatic) {
        final frame = _bounds(next, size);
        final x =
            horizontal * delta.dx > 0 &&
            (horizontal < 0
                ? frame.left <= viewport.left
                : frame.right >= viewport.right);
        final y =
            vertical * delta.dy > 0 &&
            (vertical < 0
                ? frame.top <= viewport.top
                : frame.bottom >= viewport.bottom);
        _expand(
          Offset(
            x ? horizontal * viewport.width : 0,
            y ? vertical * viewport.height : 0,
          ),
        );
      }
      // Rebase each move as the parent zooms out, so a reversal moves the
      // handle inward immediately instead of undoing the auto-expansion.
      start = next;
    }
    widget.onChanged(next);
  }

  // Edge scrolling is driven by elapsed time, not the number of pointer
  // events, so a stationary finger works at any screen refresh rate.
  void _expand(Offset velocity) {
    if (velocity == Offset.zero) {
      _expansion?.stop();
      return;
    }
    _velocity = velocity;
    final ticker = _expansion ??= createTicker((elapsed) {
      final seconds =
          (elapsed - _previous).inMicroseconds / Duration.microsecondsPerSecond;
      _previous = elapsed;
      if (seconds > 0) _resize(_velocity * seconds, automatic: true);
    });
    if (!ticker.isActive) {
      _previous = Duration.zero;
      ticker.start();
    }
  }

  Rect _resized(Size size, double dx, double dy) {
    if (widget.lockAspect) {
      final anchor =
          start.center -
          Offset(horizontal * start.width / 2, vertical * start.height / 2);
      final dw = horizontal * dx / start.width;
      final dh = vertical * dy / start.height;
      return _scaleAbout(anchor, 1 + (dw.abs() > dh.abs() ? dw : dh));
    }
    final minWidth = math.min(
      start.width,
      kMinInteractiveDimension / size.width,
    );
    final minHeight = math.min(
      start.height,
      kMinInteractiveDimension / size.height,
    );
    return Rect.fromLTRB(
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
    );
  }

  Rect _scaleAbout(Offset anchor, double scale, {Offset? pan}) {
    final size = pan == null ? context.size! : _startSize;
    final minimum = math.min(
      1.0,
      kMinInteractiveDimension / _bounds(start, size).shortestSide,
    );
    final factor = scale.clamp(minimum, 1 / start.longestSide);
    final width = math.min(1.0, start.width * factor);
    final height = math.min(1.0, start.height * factor);
    final origin =
        anchor + (start.topLeft - anchor - (pan ?? Offset.zero)) * factor;
    if (pan != null) return origin & Size(width, height);
    return Rect.fromLTWH(
      origin.dx.clamp(0.0, 1 - width),
      origin.dy.clamp(0.0, 1 - height),
      width,
      height,
    );
  }

  @override
  Widget build(BuildContext context) {
    final frame = CustomPaint(
      painter: _Frame(
        widget.selection,
        widget.onReframe != null,
        widget.rotating
            ? 9
            : _dragging
            ? 3
            : 0,
      ),
    );
    if (widget.onReframe != null) {
      return PhotoGesture(
        onStart: _start,
        onUpdate: (point, pinch) => _update(point, pinch: pinch),
        onEnd: _end,
        child: frame,
      );
    }
    return RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        // Claim drags on the image before the enclosing sheet can scroll.
        PanGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
              PanGestureRecognizer.new,
              (pan) {
                pan.gestureSettings = const DeviceGestureSettings(touchSlop: 0);
                pan.dragStartBehavior = DragStartBehavior.down;
                pan.onStart = (d) => _start(d.localPosition);
                pan.onUpdate = (d) => _update(d.localPosition);
              },
            ),
      },
      child: frame,
    );
  }
}

Rect _bounds(Rect rect, Size size) => Rect.fromLTRB(
  rect.left * size.width,
  rect.top * size.height,
  rect.right * size.width,
  rect.bottom * size.height,
);

class _Frame extends CustomPainter {
  const _Frame(this.selection, this.fullScreen, this.divisions);
  final Rect selection;
  final bool fullScreen;
  final int divisions;

  @override
  bool shouldRepaint(_Frame old) =>
      old.selection != selection ||
      old.divisions != divisions ||
      old.fullScreen != fullScreen;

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
    if (divisions > 0) {
      paint.color = Colors.white54;
      for (var i = 1; i < divisions; i++) {
        final fraction = i / divisions;
        final x = rect.left + rect.width * fraction;
        final y = rect.top + rect.height * fraction;
        canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), paint);
        canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), paint);
      }
    }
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
    if (fullScreen) {
      canvas.drawRect(
        rect,
        paint
          ..color = Colors.white70
          ..strokeWidth = 2,
      );
      canvas.drawPath(
        handles,
        paint
          ..color = Colors.white
          ..strokeWidth = 4,
      );
      return;
    }
    // Outline the frame so it remains visible on both light and dark photos.
    for (final outline in [true, false]) {
      paint.color = outline ? Colors.black54 : Colors.white;
      canvas.drawRect(rect, paint..strokeWidth = outline ? 4 : 2);
      canvas.drawPath(handles, paint..strokeWidth = outline ? 10 : 7);
    }
  }
}
