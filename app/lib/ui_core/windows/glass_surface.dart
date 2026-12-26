// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared Nagram-style glass adapter backed by prism_ui's LiquidGlass engine.

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;

/// Blur radius (dp) matching Nagram's frosted-glass capture.
const double kGlassBlurSigma = 21;
const double kGlassMenuBlurSigma = 16;

/// Translucent fill alpha for mobile header capsules, pinned strips and the
/// composer island. Nagram uses 0.76 for frosted chrome and 0.85 when liquid
/// glass is enabled; 0.80/0.84 keeps the blurred transcript visible while
/// staying legible over busy content.
const double kGlassFillAlphaLight = 0.80;
const double kGlassFillAlphaDark = 0.84;

/// Menu and reaction-bar fill needs slightly more body for legible rows over
/// busy chat content.
const double kGlassMenuFillAlphaLight = 0.825;
const double kGlassMenuFillAlphaDark = 0.85;

/// Shared translucent fill for Nagram-style frosted chrome.
Color glassFillColor(ColorScheme scheme, {double? alpha}) {
  final dark = scheme.brightness == Brightness.dark;
  return scheme.surfaceContainerHigh.withValues(
    alpha: alpha ?? (dark ? kGlassFillAlphaDark : kGlassFillAlphaLight),
  );
}

/// Shared translucent fill for popup menus and reaction bars.
Color glassMenuFillColor(ColorScheme scheme) {
  final dark = scheme.brightness == Brightness.dark;
  return glassFillColor(
    scheme,
    alpha: dark ? kGlassMenuFillAlphaDark : kGlassMenuFillAlphaLight,
  );
}

/// Nagram-like LiquidGlass parameters over the active Material palette.
///
/// Refraction, bevel and dispersion are disabled: Nagram's frosted chrome is a
/// blur + tint + rim, not iOS-style lens distortion.
prism.LiquidGlassStyle glassStyleFor(
  BuildContext context, {
  bool menu = false,
  Color? tint,
}) {
  final scheme = Theme.of(context).colorScheme;
  final dark = scheme.brightness == Brightness.dark;
  return prism.LiquidGlassStyle(
    tint: tint ?? (menu ? glassMenuFillColor(scheme) : glassFillColor(scheme)),
    blur: menu ? kGlassMenuBlurSigma : kGlassBlurSigma,
    saturation: 1.06,
    brightness: 1,
    contrast: 0,
    refraction: 0,
    bevel: 0,
    dispersion: 0,
    rim: dark ? 0.24 : 0.34,
    rimWidth: menu ? 0.75 : 0.9,
    rimTail: 0.22,
    rimFocus: 0.45,
    rimAdded: 0.18,
    hairline: 0,
    hairlineSide: 0,
  );
}

/// Nagram-style drop shadow painted outside the glass pane.
List<BoxShadow> glassShadowsFor(BuildContext context, {bool menu = false}) {
  final scheme = Theme.of(context).colorScheme;
  final dark = scheme.brightness == Brightness.dark;
  if (dark) return const <BoxShadow>[];
  return <BoxShadow>[
    BoxShadow(
      color: scheme.shadow.withValues(alpha: menu ? 0.14 : 0.11),
      blurRadius: menu ? 10 : 8,
      offset: Offset(0, menu ? 2 : 1.5),
    ),
  ];
}

/// Paints the subtle Nagram-style highlight around glass surfaces.
class GlassRimPainter extends CustomPainter {
  const GlassRimPainter({required this.radius, this.pathBuilder});
  final double radius;
  final Path Function(Size)? pathBuilder;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path =
        pathBuilder?.call(size) ??
        (Path()
          ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius))));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 / 3
      ..shader = const LinearGradient(
        colors: [Color(0x44ffffff), Color(0x22ffffff)],
      ).createShader(rect);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(GlassRimPainter oldDelegate) =>
      radius != oldDelegate.radius || pathBuilder != oldDelegate.pathBuilder;
}

GlassRimPainter nagramMenuRim(
  double radius, {
  Path Function(Size)? pathBuilder,
}) => GlassRimPainter(radius: radius, pathBuilder: pathBuilder);

/// The two circles extend 19 dp below the pill, beside the action card.
const reactionTailHeight = 19.0;

Path reactionGlassPath(
  Size size,
  double pillHeight, {
  double bubbleProgress = 1,
  required double tailInset,
  required TextDirection direction,
}) {
  final pill = Path()
    ..addRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, size.width, pillHeight),
        Radius.circular(pillHeight / 2),
      ),
    );
  final progress = bubbleProgress.clamp(0.0, 1.0);
  if (progress == 0) return pill;
  final rtl = direction == TextDirection.rtl;
  final center = Offset(rtl ? tailInset : size.width - tailInset, pillHeight);
  final big = Path()
    ..addOval(Rect.fromCircle(center: center, radius: 8 * progress));
  final small = Path()
    ..addOval(
      Rect.fromCircle(
        center: center.translate(rtl ? -8 : 8, reactionTailHeight - 4),
        radius: 4 * progress,
      ),
    );
  return Path.combine(
    PathOperation.union,
    Path.combine(PathOperation.union, pill, big),
    small,
  );
}

class GlassPathClipper extends CustomClipper<Path> {
  const GlassPathClipper(this.builder);
  final Path Function(Size) builder;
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
    required this.shadow,
  });

  final Path Function(Size size) pathBuilder;
  final BoxShadow shadow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || shadow.color.a == 0) return;
    final path = pathBuilder(size);
    final bounds = path.getBounds();
    if (bounds.isEmpty) return;
    canvas.saveLayer(
      bounds.inflate(shadow.blurRadius * 2 + 2).shift(shadow.offset),
      Paint(),
    );
    canvas.drawPath(path.shift(shadow.offset), shadow.toPaint());
    canvas.drawPath(path, Paint()..blendMode = BlendMode.clear);
    canvas.restore();
  }

  @override
  bool shouldRepaint(GlassShapeShadowPainter oldDelegate) =>
      oldDelegate.pathBuilder != pathBuilder || oldDelegate.shadow != shadow;
}

/// Thin reusable wrapper around prism_ui's LiquidGlass pane.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.radius,
    required this.child,
    this.fill,
    this.menu = false,
    this.shadow = true,
    this.width,
  });
  final double radius;
  final Widget child;
  final Color? fill;
  final bool menu;
  final bool shadow;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    return prism.LiquidGlass(
      style: glassStyleFor(context, menu: menu, tint: fill),
      borderRadius: corners,
      shadows: shadow ? glassShadowsFor(context, menu: menu) : const [],
      child: SizedBox(
        width: width,
        child: ClipRRect(
          borderRadius: corners,
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

/// Installs the shared capture host for all LiquidGlass panes in the app.
class GlassHost extends StatelessWidget {
  const GlassHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => prism.LiquidGlassScope(
    enabled: true,
    quality: prism.LiquidGlassQuality.standard,
    child: prism.LiquidGlassHost(enabled: true, child: child),
  );
}
