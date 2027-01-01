// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/widgets/loading_overlay.dart';

void main() {
  testWidgets('loading overlay blocks the page and shows only the indicator', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Positioned.fill(
              child: Center(
                child: FilledButton(
                  onPressed: () => taps++,
                  child: const Text('Underlying action'),
                ),
              ),
            ),
            const Positioned.fill(
              child: LoadingOverlay(
                semanticsLabel: 'Importing migration file…',
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Importing migration file…'), findsNothing);
    expect(find.bySemanticsLabel('Importing migration file…'), findsOneWidget);
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(find.byType(Material), findsOneWidget);
    expect(
      tester.widget<LoadingIndicator>(find.byType(LoadingIndicator)).value,
      isNull,
    );

    await tester.tap(find.text('Underlying action'), warnIfMissed: false);
    await tester.pump();
    expect(taps, 0);
  });

  testWidgets('loading overlay respects reduced motion with a static state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const LoadingOverlay(
            semanticsLabel: 'Importing migration file…',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(
      tester.widget<LoadingIndicator>(find.byType(LoadingIndicator)).value,
      0.35,
    );
  });
}
