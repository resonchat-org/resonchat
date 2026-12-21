// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/persistence/recent_searches.dart';

void main() {
  late PrefsDatabase db;
  setUp(() => db = PrefsDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('disabled searches are never persisted and disabling erases earlier queries', () async {
    await db.rememberQuery('private');
    expect(await db.getString('recent_queries'), isNull);
    await db.enableSearches(true);
    await db.rememberQuery('saved');
    expect((await db.searchHistory()).queries, ['saved']);
    await db.enableSearches(false);
    expect(await db.getString('recent_queries'), isNull);
  });

  test(
    'malformed entries are ignored and valid queries are normalized',
    () async {
      await db.enableSearches(true);
      await db.setString('recent_queries', '[');
      expect((await db.searchHistory()).queries, isEmpty);
      await db.setString('recent_queries', '[1,"", "abc", " abc "]');
      expect((await db.searchHistory()).queries, ['abc']);
    },
  );

  test(
    'the ten most recent distinct queries are ordered by last use',
    () async {
      await db.enableSearches(true);
      for (int i = 0; i < 12; i++) {
        await db.rememberQuery('$i');
      }
      await db.rememberQuery(' 3 ');
      expect((await db.searchHistory()).queries, [
        '3',
        '11',
        '10',
        '9',
        '8',
        '7',
        '6',
        '5',
        '4',
        '2',
      ]);
    },
  );
}
