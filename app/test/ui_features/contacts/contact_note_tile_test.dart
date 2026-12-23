// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/contacts/xmpp/contact_note_tile.dart';

class _Notes extends AnnotationsManager {
  String text = '';
  bool reject = false;

  @override
  Future<String> load(JID jid) async => text;

  @override
  Future<void> update(JID jid, String Function(String current) change) async {
    if (reject) throw StateError('denied');
    text = change(text);
  }
}

void main() {
  testWidgets('edit, retry, prevent a stale overwrite and remove a note', (
    tester,
  ) async {
    final notes = _Notes();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(body: ContactNoteTile(notes, 'alice@test')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Personal note');
    await tester.enterText(find.byType(TextField), 'Lunch on Monday');
    notes.reject = true;
    await tap('Save');
    expect(find.textContaining('Could not save'), findsOneWidget);
    notes.reject = false;
    await tap('Save');
    expect(notes.text, 'Lunch on Monday');
    await tap('Personal note');
    notes.text = 'Lunch on Tuesday';
    await tap('Clear');
    await tap('Save');
    expect(find.textContaining('changed elsewhere'), findsOneWidget);
    expect(notes.text, 'Lunch on Tuesday');
    await tap('Cancel');
    expect(find.text('Lunch on Tuesday'), findsOneWidget);
    await tap('Personal note');
    await tap('Clear');
    await tap('Save');
    expect(notes.text, isEmpty);
  });
}
