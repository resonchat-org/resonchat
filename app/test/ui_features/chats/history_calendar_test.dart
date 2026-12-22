// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/chats/history_calendar.dart';

void main() {
  testWidgets('a day counts local messages and opens at its oldest match', (
    tester,
  ) async {
    MessageMatch row(int hour) => MessageMatch(
      ref: const ChatRef(accountId: 'a', conversationId: 'room'),
      anchor: '$hour',
      body: '',
      timestamp: DateTime(2026, 2, 10, hour).toUtc(),
      incoming: true,
    );
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: HistoryCalendar([
            row(23),
            row(0),
          ], (hit) => selected = hit.anchor),
        ),
      ),
    );
    expect(
      find.descendant(of: find.byType(Badge), matching: find.text('2')),
      findsOneWidget,
    );
    await tester.tap(find.text('10'));
    expect(selected, '0');
  });
}
