// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared Nagram-style frosted glass rim primitives.

import 'package:material_ui/material_ui.dart';

/// Blur strength matching Nagram's downsampled 40 dp glass blur.
const double kGlassBlurSigma = 24;

/// Paints the thin top-to-bottom specular rim of a frosted glass shape.
class GlassRimPainter extends CustomPainter {
  const GlassRimPainter({
    required this.radius,
    required this.topColor,
    required this.bottomColor,
    required this.strokeWidth,
    this.pathBuilder,
  });

  final double radius;
  final Color topColor;
  final Color bottomColor;
  final double strokeWidth;

  /// Optional custom outer path; defaults to a rounded rectangle.
  final Path Function(Size size)? pathBuilder;

  @override
  void paint(Canvas canvas, Size size) {
    if (topColor.a == 0 && bottomColor.a == 0) return;
    final rect = Offset.zero & size;
    final path =
        pathBuilder?.call(size) ??
        (Path()
          ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius))));
    final inset = strokeWidth / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [topColor, bottomColor],
      ).createShader(rect.deflate(inset));
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(GlassRimPainter old) =>
      radius != old.radius ||
      topColor != old.topColor ||
      bottomColor != old.bottomColor ||
      strokeWidth != old.strokeWidth ||
      pathBuilder != old.pathBuilder;
}

/// Nagram `ActionBarMenuSubItem` glass rim: top white 0x44, bottom 0x22.
GlassRimPainter nagramMenuRim(
  double radius, {
  Path Function(Size)? pathBuilder,
}) {
  return GlassRimPainter(
    radius: radius,
    topColor: Colors.white.withValues(alpha: 0x44 / 255),
    bottomColor: Colors.white.withValues(alpha: 0x22 / 255),
    strokeWidth: 2 / 3,
    pathBuilder: pathBuilder,
  );
}

/// Nagram reaction bar silhouette with its two bubbles under the right side.
Path reactionGlassPath(
  Size size,
  double pillHeight, {
  double bubbleProgress = 1,
}) {
  final width = size.width;
  final pill = Path()
    ..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, width, pillHeight),
        Radius.circular(pillHeight / 2),
      ),
    );
  var result = pill;
  final progress = bubbleProgress.clamp(0.0, 1.0);
  if (progress > 0) {
    final big = Path()
      ..addOval(
        Rect.fromCircle(
          center: Offset(width - 36, pillHeight),
          radius: 8 * progress,
        ),
      );
    final small = Path()
      ..addOval(
        Rect.fromCircle(
          center: Offset(width - 28, pillHeight + 15),
          radius: 4 * progress,
        ),
      );
    result = Path.combine(PathOperation.union, result, big);
    result = Path.combine(PathOperation.union, result, small);
  }
  return result;
}

/// Clips a child to an arbitrary glass silhouette path.
class GlassPathClipper extends CustomClipper<Path> {
  const GlassPathClipper(this.builder);
  final Path Function(Size size) builder;

  @override
  Path getClip(Size size) => builder(size);

  @override
  bool shouldReclip(GlassPathClipper oldClipper) =>
      oldClipper.builder != builder;
}

/// Animates a soft shadow around an arbitrary glass silhouette.
class GlassShapeShadowPainter extends CustomPainter {
  const GlassShapeShadowPainter({
    required this.pathBuilder,
    required this.color,
    this.blurRadius = 6,
  });

  final Path Function(Size size) pathBuilder;
  final Color color;
  final double blurRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || color.a == 0) return;
    final path = pathBuilder(size);
    final bounds = path.getBounds();
    final sigma = blurRadius * 0.57735 + 0.5;
    final paint = Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
    canvas.saveLayer(bounds.inflate(blurRadius * 2 + 2), Paint());
    canvas.drawPath(path, paint);
    canvas.drawPath(path, Paint()..blendMode = BlendMode.clear);
    canvas.restore();
  }

  @override
  bool shouldRepaint(GlassShapeShadowPainter oldDelegate) =>
      oldDelegate.pathBuilder != pathBuilder ||
      oldDelegate.color != color ||
      oldDelegate.blurRadius != blurRadius;
}
