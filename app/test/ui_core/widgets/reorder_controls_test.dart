// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/reorder_controls.dart';

void main() {
  testWidgets('mobile uses drag handles even on tablets', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReorderControls(index: 0, count: 2, onReorder: (_, _) {}),
        ),
      ),
    );
    expect(find.byIcon(Icons.drag_handle), findsOneWidget);
  }, variant: TargetPlatformVariant.mobile());

  testWidgets(
    'desktop order buttons respect list boundaries even in narrow windows',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final moves = <(int, int)>[];
      for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
        tester.view.physicalSize = const Size(1100, 800);
        moves.clear();
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.3),
                    disableAnimations: true,
                  ),
                  child: SizedBox(
                    width: 380,
                    child: Column(
                      children: [
                        for (var index = 0; index < 3; index++)
                          ListTile(
                            title: Text('Item $index'),
                            trailing: ReorderControls(
                              index: index,
                              count: 3,
                              onReorder: (from, to) => moves.add((from, to)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final up = find.byTooltip('Move up');
        final down = find.byTooltip('Move down');
        expect(find.byIcon(Icons.drag_handle), findsNothing);
        expect(
          tester
              .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.arrow_upward).first,
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.arrow_downward).last,
              )
              .onPressed,
          isNull,
        );
        await tester.tap(up.at(1));
        await tester.tap(down.at(1));
        expect(moves, [(1, 0), (1, 2)]);
        tester.view.physicalSize = const Size(390, 800);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.drag_handle), findsNothing);
        expect(up, findsNWidgets(3));
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
