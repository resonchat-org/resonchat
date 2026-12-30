// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

void main() {
  test('reference menu durations match Telegram Desktop and Nagram', () {
    expect(desktopMenuShowDuration, const Duration(milliseconds: 200));
    expect(desktopMenuHideDuration, const Duration(milliseconds: 150));
    expect(mobileMenuShowDuration, const Duration(milliseconds: 150));
    expect(mobileMenuDismissDuration, const Duration(milliseconds: 220));
  });

  test('Android reference interpolators use the exact platform curves', () {
    for (final t in [0.0, 0.25, 0.5, 0.75, 1.0]) {
      expect(
        androidAccelerateDecelerate(t),
        closeTo(math.cos((t + 1) * math.pi) / 2 + 0.5, 1e-9),
      );
    }
    expect(androidAccelerateDecelerate(0), 0);
    expect(androidAccelerateDecelerate(1), 1);

    // OvershootInterpolator(0.5) peaks above 1, then settles at 1.
    expect(androidOvershoot(0, 0.5), closeTo(0, 1e-9));
    expect(androidOvershoot(1, 0.5), closeTo(1, 1e-9));
    expect(androidOvershoot(0.75, 0.5), greaterThan(1.0));

    // OvershootInterpolator(2.0) matches Android's default tension.
    expect(androidOvershoot(0.5, 2.0), closeTo(1.125, 1e-9));
  });

  testWidgets('mobile overlay menu follows Nagram compact metrics', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  showAppContextMenu<void>(
                    context,
                    anchor: const Rect.fromLTWH(330, 40, 0, 0),
                    entries: [
                      for (var i = 0; i < 6; i++)
                        AppMenuEntry<void>(
                          value: null,
                          label: 'Item $i',
                          icon: Icons.info_outline,
                        ),
                    ],
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final card = tester.widget<AppMenuCard>(find.byType(AppMenuCard));
    expect(card.overlay, isTrue);
    expect(card.width, 196);
    final size = tester.getSize(find.byType(AppMenuCard));
    expect(size.width, 196);
    expect(size.height, 6 * 48 + 5 + 5);
  });

  testWidgets('desktop reveal clips the final-size content from the corner', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = AnimationController(
      vsync: tester,
      duration: desktopMenuShowDuration,
    );
    addTearDown(controller.dispose);
    const child = SizedBox(
      key: ValueKey('panel'),
      width: 200,
      height: 300,
      child: Text('Menu item'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        home: Center(
          child: PanelMenuReveal(
            animation: controller,
            desktop: true,
            alignment: Alignment.topRight,
            child: child,
          ),
        ),
      ),
    );
    controller.value = 0.5;
    await tester.pump();

    expect(find.byType(ClipRect), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(PanelMenuReveal),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('panel'))),
      const Size(200, 300),
    );

    final clipper = tester.widget<ClipRect>(find.byType(ClipRect)).clipper!;
    final clip = clipper.getClip(const Size(200, 300));
    expect(clip.right, 200);
    expect(clip.top, 0);
    expect(clip.width, lessThan(200));
    expect(clip.height, lessThan(300));

    final panel = find.byKey(const ValueKey('panel'));
    final element = tester.element(panel);
    controller.value = 1;
    await tester.pump();
    expect(
      tester.widget<ClipRect>(find.byType(ClipRect)).clipBehavior,
      Clip.none,
    );
    expect(tester.element(panel), same(element));
    controller.reverse();
    await tester.pump();
    expect(tester.element(panel), same(element));
    await tester.pumpAndSettle();
  });

  testWidgets('mobile header overflow opens over the title bar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppContextMenu<void>(
              context,
              anchor: const Rect.fromLTWH(330, 72, 44, 44),
              overlayFromTop: true,
              entries: const [
                AppMenuEntry<void>(value: null, label: 'Details'),
              ],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final menu = find.byType(AppMenuCard);
    expect(tester.getTopLeft(menu).dy, 8);
    expect(tester.getTopRight(menu).dx, 382);
    expect(tester.widget<AppMenuCard>(menu).overlay, isTrue);
  });
}
