// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/search_filter.dart';
import 'package:resonchat/ui_core/widgets/search_scaffold.dart';

enum _Type { any, file }

void main() {
  for (final desktop in [false, true]) {
    testWidgets(
      'type filter opens and clears without resetting the search',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 980 : 320, 640);
        addTearDown(tester.view.reset);
        final query = TextEditingController(text: 'hello');
        addTearDown(query.dispose);
        var type = _Type.any;
        final longLabel = 'Document ' * 6;
        await tester.pumpWidget(
          MaterialApp(
            theme: desktop ? AppThemeTokens.light() : AppThemeTokens.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(desktop ? 1 : 1.6),
                disableAnimations: !desktop,
              ),
              child: child!,
            ),
            home: StatefulBuilder(
              builder: (context, update) => SearchScaffold(
                query: query,
                hint: 'Search',
                autofocus: false,
                onChanged: (_) {},
                onSubmitted: (_) {},
                onClear: query.clear,
                activeFilters: type == _Type.any ? 0 : 1,
                filters: [
                  SearchTypeFilter(
                    title: 'Type',
                    value: type,
                    unfiltered: _Type.any,
                    labels: {_Type.any: 'All', _Type.file: longLabel},
                    onChanged: (next) => update(() => type = next),
                  ),
                ],
                child: const SizedBox(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byType(InputChip);
        expect(tester.widget<InputChip>(button).selected, isFalse);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(longLabel));
        await tester.pumpAndSettle();
        expect(type, _Type.file);
        expect(tester.widget<InputChip>(button).selected, isTrue);
        final l = tester.element(button).l10n;
        final toggle = find.byTooltip(l.searchFilters);
        if (desktop) {
          expect(toggle, findsNothing);
        } else {
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(button, findsNothing);
          expect(find.text('1'), findsOneWidget);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.widget<InputChip>(button).selected, isTrue);
        }
        final clear = find.descendant(
          of: button,
          matching: find.byIcon(Icons.close),
        );
        await tester.ensureVisible(clear);
        await tester.tap(clear);
        await tester.pumpAndSettle();
        expect(type, _Type.any);
        expect(query.text, 'hello');
        expect(find.text(longLabel), findsNothing);
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }
}
