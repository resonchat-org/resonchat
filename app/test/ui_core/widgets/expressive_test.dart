// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';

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
    expect(material.borderRadius, BorderRadius.circular(AppDimens.cardRadius));
    expect(material.color, AppThemeTokens.light().colorScheme.surfaceBright);
    expect(find.byType(Divider), findsNothing);
    await tester.tap(find.text('Settings'));
    expect(tapped, 1);
  });

  testWidgets('enabling reduced motion finishes a running entrance', (
    tester,
  ) async {
    const entrance = ExpressiveEntrance(child: Text('Entry'));
    await tester.pumpWidget(wrap(entrance));
    await tester.pump(const Duration(milliseconds: 30));
    final fade = find
        .descendant(
          of: find.byType(ExpressiveEntrance),
          matching: find.byType(FadeTransition),
        )
        .first;
    expect(tester.widget<FadeTransition>(fade).opacity.value, lessThan(1));
    await tester.pumpWidget(wrap(entrance, reduceMotion: true));
    await tester.pump();
    expect(
      tester.widget<FadeTransition>(fade).opacity.value,
      closeTo(1, 0.001),
    );
  });

  testWidgets('empty state stays readable in a short viewport', (tester) async {
    tester.view.physicalSize = const Size(320, 140);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
    await tester.ensureVisible(find.text('Pick a chat'));
    await tester.pumpAndSettle();
    expect(find.text('Pick a chat').hitTestable(), findsOneWidget);
    expect(find.byIcon(Icons.forum_outlined), findsOneWidget);
  });
}
