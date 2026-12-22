// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Read ring drawn to the left of an outgoing bubble.
//
// The stroke is always there. The inside is a separate shape: nothing when
// nobody has read, a sector for a partial group, a check when everyone has.
// Tapping is only wired for a private non-anonymous room.

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

const double _ringSize = 15;
const double _stroke = 1.6;

/// Outer ring plus the inner graphic for [fraction] in `0…1`.
class ReadRing extends StatelessWidget {
  const ReadRing({super.key, required this.fraction, this.onTap});

  final double fraction;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final clamped = fraction.clamp(0.0, 1.0);
    final ring = SizedBox(
      width: _ringSize,
      height: _ringSize,
      child: CustomPaint(
        painter: _ReadRingPainter(
          fraction: clamped,
          ringColor: clamped > 0 ? tg.online : tg.textSecondary,
          fillColor: tg.online,
        ),
      ),
    );
    if (onTap == null) return ring;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ring,
    );
  }
}

void _drawCheck(Canvas canvas, Offset center, double radius, Paint stroke) {
  final path = Path()
    ..moveTo(center.dx - radius * 0.38, center.dy + radius * 0.02)
    ..lineTo(center.dx - radius * 0.08, center.dy + radius * 0.32)
    ..lineTo(center.dx + radius * 0.42, center.dy - radius * 0.28);
  canvas.drawPath(path, stroke);
}

class _ReadRingPainter extends CustomPainter {
  _ReadRingPainter({
    required this.fraction,
    required this.ringColor,
    required this.fillColor,
  });

  final double fraction;
  final Color ringColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - _stroke / 2;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = ringColor;
    canvas.drawCircle(center, radius, stroke);
    if (fraction >= 1) {
      _drawCheck(canvas, center, radius, stroke);
      return;
    }
    if (fraction <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - _stroke - 1),
      -math.pi / 2,
      math.pi * 2 * fraction,
      true,
      Paint()..color = fillColor,
    );
  }

  @override
  bool shouldRepaint(_ReadRingPainter old) =>
      old.fraction != fraction ||
      old.ringColor != ringColor ||
      old.fillColor != fillColor;
}
