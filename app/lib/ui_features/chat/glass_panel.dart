// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Nagram-style frosted glass surface used by the mobile composer island, the
// chat header cards and other floating chrome over the transcript.

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/windows/glass_surface.dart';

export 'package:resonchat/ui_core/windows/glass_surface.dart'
    show GlassRimPainter, kGlassBlurSigma;

/// A translucent frosted panel with Nagram's top/bottom rim highlight.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.radius,
    required this.fill,
    required this.child,
    this.shadow = true,
    this.blurSigma = kGlassBlurSigma,
    this.strokeWidth = 0.67,
  });

  final double radius;
  final Color fill;
  final Widget child;

  /// Whether the panel carries a subtle elevation shadow.
  final bool shadow;

  /// Backdrop blur sigma in logical pixels.
  final double blurSigma;

  /// Glass rim stroke width.
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final corners = BorderRadius.circular(radius);
    final topRim = Colors.white.withValues(alpha: dark ? 0.157 : 0.55);
    final bottomRim = Colors.white.withValues(alpha: dark ? 0.078 : 0.28);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: dark
                      ? Colors.transparent
                      : colors.shadow.withValues(alpha: 0.125),
                  blurRadius: 6,
                  offset: const Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: corners,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: CustomPaint(
            foregroundPainter: GlassRimPainter(
              radius: radius,
              topColor: topRim,
              bottomColor: bottomRim,
              strokeWidth: strokeWidth,
            ),
            child: ColoredBox(
              color: fill,
              child: Material(type: MaterialType.transparency, child: child),
            ),
          ),
        ),
      ),
    );
  }
}
