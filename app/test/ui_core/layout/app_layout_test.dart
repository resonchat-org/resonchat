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

  testWidgets(
    'native desktop switches to mobile layout below 840 and back to desktop',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (width, expected) in const [
        (480.0, AppLayout.mobileCompact),
        (839.99, AppLayout.mobileCompact),
        (840.0, AppLayout.desktop),
        (1200.0, AppLayout.desktop),
      ]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                expect(AppLayout.of(context), expected);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
      }
    },
    variant: TargetPlatformVariant.desktop(),
  );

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
