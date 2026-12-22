// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';

void main() {
  for (final platform in TargetPlatform.values) {
    test('web always follows available width on $platform', () {
      expect(
        AppLayout.resolve(platform, web: true, width: 839.99),
        AppLayout.mobileCompact,
      );
      expect(
        AppLayout.resolve(platform, web: true, width: 840),
        AppLayout.mobileExpanded,
      );
    });
  }

  testWidgets('native desktop stays split even in a narrow portrait window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            expect(AppLayout.of(context), AppLayout.desktop);
            expect(AppLayout.of(context).split, isTrue);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('mobile switches by width irrespective of orientation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in const [Size(640, 360), Size(840, 960), Size(839, 960)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              expect(AppLayout.of(context).split, size.width >= 840);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    }
  }, variant: TargetPlatformVariant.mobile());
}
