// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/motion.dart';

/// A one-shot reveal for a newly opened desktop window's Flutter surface.
class WindowEntrance extends StatelessWidget {
  const WindowEntrance({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: motionDuration(context, kMotionBase),
    child: child,
    builder: (context, progress, child) => Opacity(
      opacity: kMotionEnter.transform(progress),
      child: Transform.scale(
        scale: 0.96 + 0.04 * kMotionBaseCurve.transform(progress),
        child: child,
      ),
    ),
  );
}
