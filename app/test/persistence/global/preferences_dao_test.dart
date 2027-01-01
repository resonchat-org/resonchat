// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';

void main() {
  test(
    'translation prefs default to DeepL after LibreTranslate removal',
    () async {
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = db.preferencesDao;
      expect((await prefs.loadTranslation()).engine, TranslationEngineId.deepL);
      await prefs.setString(prefTranslationEngineKey, 'libretranslate');
      expect((await prefs.loadTranslation()).engine, TranslationEngineId.deepL);
      await prefs.saveTranslation(
        const TranslationPrefs(
          engine: TranslationEngineId.deepL,
          apiKey: ' test-key ',
          deepLPro: true,
        ),
      );
      final saved = await prefs.loadTranslation();
      expect(saved.engine, TranslationEngineId.deepL);
      expect(saved.apiKey, 'test-key');
      expect(saved.deepLPro, isTrue);
    },
  );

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
