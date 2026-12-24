// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Floating tonal card used for the composer island. Kept under its historical
// name for source compatibility with chat widgets; it is an opaque Material 3
// Expressive surface, not a blur.

import 'package:material_ui/material_ui.dart';

/// A rounded tonal panel that floats above the transcript.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.radius,
    required this.fill,
    required this.child,
    this.shadow = true,
  });

  final double radius;
  final Color fill;
  final Widget child;

  /// Whether the panel carries a subtle elevation shadow.
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final corners = BorderRadius.circular(radius);
    return Material(
      color: fill,
      elevation: shadow ? 2 : 0,
      shadowColor: colors.shadow.withValues(alpha: 0.22),
      borderRadius: corners,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
