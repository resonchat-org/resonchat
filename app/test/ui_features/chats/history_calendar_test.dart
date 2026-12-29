// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/history_calendar.dart';

void main() {
  for (final narrow in [false, true]) {
    testWidgets(
      'combine days, overlapping ranges and cross-month dates (narrow: $narrow)',
      (tester) async {
        await tester.binding.setSurfaceSize(
          narrow ? const Size(320, 600) : const Size(760, 600),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        DateTime day(int day) => DateTime(2026, 1, day);
        var selected = <DateTime>{};
        await tester.pumpWidget(
          MaterialApp(
            theme: narrow ? AppThemeTokens.dark() : AppThemeTokens.light(),
            locale: Locale(narrow ? 'zh' : 'en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  textScaler: TextScaler.linear(narrow ? 1.3 : 1),
                ),
                child: StatefulBuilder(
                  builder: (context, update) => Column(
                    children: [
                      Text(historyDateLabel(context, selected)),
                      HistoryCalendar(
                        counts: {
                          for (final n in [30, 31, 32, 33, 35, 42]) day(n): 7,
                        },
                        selected: selected,
                        onChanged: (days) => update(() => selected = days),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final context = tester.element(find.byType(HistoryCalendar));
        final material = MaterialLocalizations.of(context);
        final l = context.l10n;
        Future<void> tap(String label) async {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }

        await tap('11');
        await tap('4');
        await tap('6');
        expect(selected, {day(42), day(35)});
        await tap(l.calendarRange);
        await tap('4');
        await tap('1');
        expect(selected, {for (var n = 32; n <= 35; n++) day(n), day(42)});
        await tap(l.calendarRange);
        await tap('2');
        await tester.tap(find.byTooltip(material.previousMonthTooltip));
        await tester.pumpAndSettle();
        await tap('30');
        expect(selected, {for (var n = 30; n <= 35; n++) day(n), day(42)});
        await tap('31');
        expect(selected.contains(day(31)), isFalse);
        expect(find.text(l.calendarDays(6)), findsOneWidget);
      },
    );
  }
}
