// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Nagram-style frosted glass surface used by the mobile composer island, the
// chat header cards and other floating chrome over the transcript.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/windows/glass_surface.dart';

export 'package:resonchat/ui_core/windows/glass_surface.dart'
    show
        GlassHost,
        GlassSurface,
        glassFillColor,
        glassMenuFillColor,
        glassShadowsFor,
        glassStyleFor,
        kGlassFillAlphaDark,
        kGlassFillAlphaLight,
        kGlassMenuBlurSigma;

/// The mobile header and composer float over the same scrolling transcript.
Color chatBarGlassFill(ColorScheme scheme) => glassFillColor(
  scheme,
  alpha: scheme.brightness == Brightness.dark ? 0.72 : 0.68,
);

/// A translucent frosted panel styled like Nagram's mobile glass chrome.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.radius,
    required this.fill,
    required this.child,
    this.shadow = true,
    this.menu = false,
  });

  final double radius;
  final Color fill;
  final Widget child;

  /// Whether the panel carries a subtle elevation shadow.
  final bool shadow;

  /// Use the denser menu/reaction-bar glass variant.
  final bool menu;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: radius,
      fill: fill,
      menu: menu,
      shadow: shadow,
      child: child,
    );
  }
}
