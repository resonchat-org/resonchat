// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/global/global_database.dart';

void main() {
  test('history sync preferences commit as one setting', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final prefs = db.preferencesDao;
    await prefs.setHistorySync(mode: 'count', count: 500, days: 7);
    final before = await prefs.historySync();
    expect(before, (mode: 'count', count: '500', days: '7'));
    await db.customStatement('''
      CREATE TRIGGER reject_days BEFORE INSERT ON prefs
      WHEN NEW.key = 'pref_history_sync_days'
      BEGIN SELECT RAISE(ABORT,'interrupted'); END
    ''');
    await expectLater(
      prefs.setHistorySync(mode: 'days', count: 200, days: 14),
      throwsA(anything),
    );
    expect(await prefs.historySync(), before);
  });
}
