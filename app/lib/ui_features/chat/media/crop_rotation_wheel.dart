// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart' show HapticFeedback;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';

/// Drag the ruler beneath the stationary center mark to straighten a photo.
class CropRotationWheel extends StatefulWidget {
  const CropRotationWheel({
    super.key,
    required this.angle,
    required this.accent,
    required this.ink,
    required this.onChanged,
    required this.onDragging,
  });

  final double angle;
  final Color accent, ink;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool> onDragging;

  @override
  State<CropRotationWheel> createState() => _CropRotationWheelState();
}

const _step = 2.5;

class _CropRotationWheelState extends State<CropRotationWheel> {
  late double _dragAngle;

  void _drag(DragUpdateDetails details) {
    final previous = _dragAngle;
    _dragAngle = (_dragAngle - details.delta.dx / (math.pi * 1.65)).clamp(
      -PhotoTransform.maxAngle,
      PhotoTransform.maxAngle,
    );
    if ((_dragAngle / _step).floor() != (previous / _step).floor()) {
      HapticFeedback.selectionClick();
    }
    widget.onChanged(_dragAngle.abs() < .05 ? 0 : _dragAngle);
  }

  @override
  Widget build(BuildContext context) {
    String degrees(double angle) =>
        '${angle.abs() < .05 ? '0.0' : angle.toStringAsFixed(1)}°';
    final label = degrees(widget.angle);
    final higher = math.min(widget.angle + .5, PhotoTransform.maxAngle);
    final lower = math.max(widget.angle - .5, -PhotoTransform.maxAngle);
    return Semantics(
      label: context.l10n.photoStraighten,
      value: label,
      increasedValue: degrees(higher),
      decreasedValue: degrees(lower),
      onIncrease: higher == widget.angle
          ? null
          : () => widget.onChanged(higher),
      onDecrease: lower == widget.angle ? null : () => widget.onChanged(lower),
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) {
          _dragAngle = widget.angle;
          widget.onDragging(true);
        },
        onHorizontalDragUpdate: _drag,
        onHorizontalDragEnd: (_) => widget.onDragging(false),
        onHorizontalDragCancel: () => widget.onDragging(false),
        child: CustomPaint(
          painter: _Ticks(widget.angle, widget.ink, widget.accent),
          child: Align(
            alignment: Alignment.topCenter,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: widget.ink),
            ),
          ),
        ),
      ),
    );
  }
}

class _Ticks extends CustomPainter {
  const _Ticks(this.angle, this.ink, this.accent);
  final double angle;
  final Color ink, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(const Offset(0, 5));
    final paint = Paint();
    // Project ticks onto a half circle: they compress and fade at the edges.
    final first = ((angle - PhotoTransform.maxAngle) / _step).ceil();
    final last = ((angle + PhotoTransform.maxAngle) / _step).floor();
    for (var i = first; i <= last; i++) {
      final degrees = i * _step;
      final x = math.sin((degrees - angle) * math.pi / 90);
      final selected =
          degrees >= math.min(0, angle) && degrees <= math.max(0, angle);
      paint.color = (selected ? accent : ink).withValues(alpha: 1 - x * x);
      canvas.drawRect(
        Rect.fromCenter(
          center: center.translate(x * center.dx, 0),
          width: i == 0 ? 2 : 1,
          height: i == 0 ? 16 : 12,
        ),
        paint,
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: 2.5, height: 22),
        const Radius.circular(2),
      ),
      paint..color = accent,
    );
  }

  @override
  bool shouldRepaint(_Ticks old) =>
      old.angle != angle || old.ink != ink || old.accent != accent;
}
