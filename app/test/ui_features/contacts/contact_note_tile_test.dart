// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/contacts/xmpp/contact_note_tile.dart';

class _Notes extends AnnotationsManager {
  String text = '';
  bool reject = false;

  @override
  Future<String> load(JID jid) async {
    reads++;
    if (offline) throw TimeoutException('offline');
    return text;
  }

  int reads = 0;
  bool offline = false;

  @override
  Future<void> update(JID jid, String Function(String current) change) async {
    if (reject) throw StateError('denied');
    text = change(text);
  }
}

void main() {
  testWidgets('offline notes are readable but cannot be edited', (
    tester,
  ) async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.cacheDao.cacheContactNotes({'alice@test': 'Offline note'});
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ContactNoteTile((
              manager: null,
              peer: 'alice@test',
              cache: db.cacheDao,
            )),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Offline note'), findsOneWidget);
    expect(tester.widget<ListTile>(find.byType(ListTile)).onTap, isNull);
  });

  testWidgets('a timeout keeps the disk note until explicit retry', (
    tester,
  ) async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.cacheDao.cacheContactNotes({'alice@test': 'Offline note'});
    final notes = _Notes()..offline = true;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ContactNoteTile((
              manager: notes,
              peer: 'alice@test',
              cache: db.cacheDao,
            )),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    expect(notes.reads, 1);
    expect(find.text('Offline note'), findsOneWidget);
    notes
      ..offline = false
      ..text = 'Current note';
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(notes.reads, 2);
    expect(find.text('Current note'), findsOneWidget);
  });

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
          home: Scaffold(
            body: ContactNoteTile((
              manager: notes,
              peer: 'alice@test',
              cache: null,
            )),
          ),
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
