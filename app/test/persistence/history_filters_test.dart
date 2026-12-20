// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/account/status_sharing.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/persistence/recent_searches.dart';

void main() {
  test(
    'sharing time is opt-in and independent of other status controls',
    () async {
      final db = PrefsDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      expect(await StatusSharing.timeZone.read(db), isFalse);
      await StatusSharing.timeZone.write(db, true);
      await StatusSharing.presence.write(db, false);
      expect(await StatusSharing.timeZone.read(db), isTrue);
      expect(await StatusSharing.readReceipts.read(db), isTrue);
      expect(await StatusSharing.presence.read(db), isFalse);
    },
  );

  test('recent search storage is opt-in, bounded, deduplicated and erased when disabled', () async {
    final db = PrefsDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.rememberQuery('secret');
    expect(await db.getString('recent_queries'), isNull);
    await db.enableSearches(true);
    for (int i = 0; i < 12; i++) {
      await db.rememberQuery('$i');
    }
    await db.rememberQuery(' 3 ');
    final values = await db.recentSearches();
    expect(values, hasLength(10));
    expect(values.first, '3');
    expect(values.toSet(), hasLength(10));
    await db.enableSearches(false);
    expect(await db.getString('recent_queries'), isNull);
  });
  test('filters combine sender, half-open local dates and attachment type', () {
    final filter = (
      sender: 'Alice',
      start: DateTime(2026, 1, 2),
      end: DateTime(2026, 1, 3),
      type: HistoryType.image,
      calendar: false,
    );
    bool match(int day, String author, String mime) => filter.matches(
      author: author,
      time: DateTime(2026, 1, day),
      body: '',
      mime: mime,
      attached: true,
    );
    expect(match(2, '@alice:example.org', 'image/png'), isTrue);
    expect(match(3, 'Alice', 'image/png'), isFalse);
    expect(match(2, 'Bob', 'image/png'), isFalse);
    expect(match(2, 'Alice', 'audio/aac'), isFalse);
  });
}
