// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/global/global_database.dart';

void main() {
  late GlobalDatabase db;
  setUp(() => db = GlobalDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('disabled searches are never persisted and disabling erases earlier queries', () async {
    await db.recentActivityDao.rememberQuery('private');
    expect(await db.preferencesDao.getString('recent_queries'), isNull);
    await db.recentActivityDao.enableSearches(true);
    await db.recentActivityDao.rememberQuery('saved');
    expect((await db.recentActivityDao.searchHistory()).queries, ['saved']);
    await db.recentActivityDao.enableSearches(false);
    expect(await db.preferencesDao.getString('recent_queries'), isNull);
  });

  test(
    'malformed entries are ignored and valid queries are normalized',
    () async {
      await db.recentActivityDao.enableSearches(true);
      await db.preferencesDao.setString('recent_queries', '[');
      expect((await db.recentActivityDao.searchHistory()).queries, isEmpty);
      await db.preferencesDao.setString(
        'recent_queries',
        '[1,"", "abc", " abc "]',
      );
      expect((await db.recentActivityDao.searchHistory()).queries, ['abc']);
    },
  );

  test(
    'the ten most recent distinct queries are ordered by last use',
    () async {
      await db.recentActivityDao.enableSearches(true);
      for (int i = 0; i < 12; i++) {
        await db.recentActivityDao.rememberQuery('$i');
      }
      await db.recentActivityDao.rememberQuery(' 3 ');
      expect((await db.recentActivityDao.searchHistory()).queries, [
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
