// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

/// Keep counts legible independently of the navigation icon's selection tint.
class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Keep a three-character label within the icon slot at large font sizes.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Badge.count(
        count: count,
        maxCount: 99,
        isLabelVisible: count > 0,
        child: child,
      ),
    );
  }
}
