// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';

void main() {
  for (final (language, full, short) in [
    ('zh', '2024年3月8日', '3月8日'),
    ('en', 'March 8, 2024', 'Mar 8'),
  ]) {
    testWidgets('chat dates use the $language calendar format', (tester) async {
      final now = DateTime.now();
      final date = DateTime(2024, 3, 8);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                DateSeparator(date: now),
                DateSeparator(date: DateUtils.addDaysToDate(now, -1)),
                DateSeparator(date: date),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(DateSeparator).first).l10n;
      expect(find.text(l.today), findsOneWidget);
      expect(find.text(l.yesterday), findsOneWidget);
      expect(find.text(full), findsOneWidget);
      expect(l.chatListDate(date), short);
    });
  }
}
