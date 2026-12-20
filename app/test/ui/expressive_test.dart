// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui/expressive.dart';
import 'package:resonchat/ui/theme.dart';

Widget wrap(Widget child, {bool reduceMotion = false}) => MaterialApp(
  theme: AppThemeTokens.light(),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: child),
  ),
);

void main() {
  testWidgets('group card renders rounded tonal container and tiles', (
    tester,
  ) async {
    var tapped = 0;
    await tester.pumpWidget(
      wrap(
        ExpressiveGroup(
          children: [
            ExpressiveTile(
              icon: Icons.settings,
              title: 'Settings',
              subtitle: 'Sub',
              onTap: () => tapped++,
            ),
          ],
        ),
      ),
    );
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Sub'), findsOneWidget);
    expect(find.byType(ExpressiveCard), findsOneWidget);
    final material = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(ExpressiveCard),
            matching: find.byType(Material),
          )
          .first,
    );
    final shape = material.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius, BorderRadius.circular(22));
    await tester.tap(find.text('Settings'));
    expect(tapped, 1);
  });

  testWidgets('press scale shrinks on press and honours reduced motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        Center(
          child: PressScale(
            onTap: () {},
            child: const SizedBox(width: 100, height: 50),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressScale)),
    );
    await tester.pump(const Duration(milliseconds: 160));
    var scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    expect(scale.scale, lessThan(1));
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      wrap(
        Center(
          child: PressScale(
            onTap: () {},
            child: const SizedBox(width: 100, height: 50),
          ),
        ),
        reduceMotion: true,
      ),
    );
    final gesture2 = await tester.startGesture(
      tester.getCenter(find.byType(PressScale)),
    );
    await tester.pump();
    scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    expect(scale.duration, Duration.zero);
    await gesture2.up();
  });

  testWidgets('empty state shows title and subtitle', (tester) async {
    await tester.pumpWidget(
      wrap(
        const ExpressiveEmptyState(
          icon: Icons.forum_outlined,
          title: 'Nothing here',
          subtitle: 'Pick a chat',
        ),
      ),
    );
    expect(find.text('Nothing here'), findsOneWidget);
    expect(find.text('Pick a chat'), findsOneWidget);
    expect(find.byIcon(Icons.forum_outlined), findsOneWidget);
  });
}
