// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Motion tokens and shared widgets. Page routes use the shared MD3 push transition.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

void main() {
  test('every platform uses the shared MD3E spatial page transition', () {
    final theme = AppThemeTokens.light();
    expect(theme.pageTransitionsTheme.builders, isNotEmpty);
    for (final builder in theme.pageTransitionsTheme.builders.values) {
      expect(builder, isA<Md3PageTransitionsBuilder>());
      expect(builder.transitionDuration, Md3Motion.defaultSpatialDuration);
      expect(builder.reverseTransitionDuration, Md3Motion.fastSpatialDuration);
    }
  });

  test('MD3E motion tokens use spring specs and durations', () {
    expect(kMotionFast, const Duration(milliseconds: 150));
    expect(kMotionBase, const Duration(milliseconds: 250));
    expect(kMotionSlow, const Duration(milliseconds: 400));
    expect(Md3Motion.fastSpatial.duration, const Duration(milliseconds: 350));
    expect(
      Md3Motion.defaultSpatial.duration,
      const Duration(milliseconds: 500),
    );
    expect(Md3Motion.slowSpatial.duration, const Duration(milliseconds: 650));
    expect(Md3Motion.fastSpatialSpring.stiffness, 800);
    expect(Md3Motion.defaultEffectsSpring.stiffness, 1600);
    expect(Md3Motion.slowEffectsSpring.stiffness, 800);
  });

  test('spatial springs may overshoot while effects springs never do', () {
    expect(Md3Motion.fastSpatial.transform(0), 0);
    expect(Md3Motion.fastSpatial.transform(1), 1);
    var maxSpatial = 0.0;
    var maxEffects = 0.0;
    for (var i = 1; i < 100; i++) {
      final t = i / 100;
      maxSpatial = math.max(maxSpatial, Md3Motion.fastSpatial.transform(t));
      maxEffects = math.max(maxEffects, Md3Motion.defaultEffects.transform(t));
    }
    expect(maxSpatial, greaterThan(1.0), reason: 'expressive spatial bounce');
    expect(maxEffects, lessThanOrEqualTo(1.0), reason: 'effects are damped');
  });

  testWidgets('collapse keeps content at its natural cross-axis width', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 120,
              child: MotionCollapse(
                visible: true,
                child: Text('short translation'),
              ),
            ),
          ),
        ),
      ),
    );

    final size = tester.widget<SizeTransition>(find.byType(SizeTransition));
    expect(
      size.fixedCrossAxisSizeFactor,
      1.0,
      reason: 'a vertical collapse must not stretch the child to full width',
    );
  });
}
