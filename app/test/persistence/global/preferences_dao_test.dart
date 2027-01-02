// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';

void main() {
  test('OpenAI settings round-trip both protocols and trim model', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = db.preferencesDao;
    expect((await dao.loadTranslation()).model, isEmpty);
    for (final id in [
      TranslationEngineId.openAiChatCompletions,
      TranslationEngineId.openAiResponses,
    ]) {
      await dao.saveTranslation(
        TranslationPrefs(
          engine: id,
          baseUrl: ' https://example.test/v1 ',
          apiKey: ' fake ',
          deepLPro: false,
          model: ' test-model ',
        ),
      );
      final value = await dao.loadTranslation();
      expect(value.engine, id);
      expect(value.baseUrl, 'https://example.test/v1');
      expect(value.apiKey, 'fake');
      expect(value.model, 'test-model');
    }
    await dao.saveTranslation(TranslationPrefs.defaults);
    expect(await dao.getString(prefTranslationModelKey), isEmpty);
  });

  test('stored LibreTranslate settings retain the endpoint and key', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = db.preferencesDao;
    expect((await dao.loadTranslation()).engine, TranslationEngineId.deepL);
    await dao.setString(prefTranslationEngineKey, 'libretranslate');
    await dao.setString(prefTranslationBaseUrlKey, 'https://translate.example');
    await dao.setString(prefTranslationApiKeyKey, 'test-key');
    final saved = await dao.loadTranslation();
    expect(saved.engine, TranslationEngineId.libreTranslate);
    expect(saved.baseUrl, 'https://translate.example');
    expect(saved.apiKey, 'test-key');
    expect(saved.revision, TranslationPrefs.defaults.revision);
    await dao.saveTranslation(saved);
    final unchanged = await dao.loadTranslation();
    expect(unchanged.baseUrl, saved.baseUrl);
    expect(unchanged.revision, saved.revision);
  });

  test('only changed translation settings rotate consent and notify', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final dao = db.preferencesDao;
    TranslationPrefs settings(String key) => TranslationPrefs(
      engine: TranslationEngineId.openAiResponses,
      baseUrl: 'https://example.test/v1',
      model: 'test-model',
      apiKey: key,
      deepLPro: false,
    );
    await dao.saveTranslation(settings('first'));
    final changes = StreamIterator(dao.watchTranslation());
    addTearDown(changes.cancel);
    expect(await changes.moveNext(), isTrue);
    final first = changes.current;
    expect(first.revision, isNot(TranslationPrefs.defaults.revision));
    expect(first.revision, (await dao.loadTranslation()).revision);

    final next = changes.moveNext();
    await dao.setThemeMode('dark');
    await dao.saveTranslation(settings(' first '));
    expect((await dao.loadTranslation()).revision, first.revision);
    await dao.saveTranslation(settings('second'));
    expect(await next, isTrue);
    final second = changes.current;
    expect(second.apiKey, 'second');
    expect(second.revision, isNot(first.revision));
    expect(second.revision, (await dao.loadTranslation()).revision);

    // Changing back must not revive the old consent, even with a stale object.
    final restored = changes.moveNext();
    await dao.saveTranslation(first);
    expect(await restored, isTrue);
    expect(changes.current.apiKey, 'first');
    expect(
      changes.current.revision,
      isNot(isIn([first.revision, second.revision])),
    );
  });

  test(
    'a failed revision write rolls back the entire translation change',
    () async {
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = db.preferencesDao;
      await db.customStatement('''
        CREATE TRIGGER reject_revision BEFORE INSERT ON prefs
        WHEN NEW.key = '$prefTranslationRevisionKey'
        BEGIN SELECT RAISE(ABORT,'interrupted'); END
      ''');
      await expectLater(
        dao.saveTranslation(
          const TranslationPrefs(
            engine: TranslationEngineId.deepL,
            apiKey: 'test-key',
            deepLPro: true,
          ),
        ),
        throwsA(anything),
      );
      expect(await dao.getString(prefTranslationApiKeyKey), isNull);
      expect(await dao.loadTranslation(), same(TranslationPrefs.defaults));
    },
  );

  test(
    'an unknown translation engine uses defaults without saved credentials',
    () async {
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = db.preferencesDao;
      await dao.setString(prefTranslationEngineKey, 'unknown-engine');
      await dao.setString(prefTranslationApiKeyKey, 'test-key');
      final prefs = await dao.loadTranslation();
      final service = TranslationService(
        clientFactory: () =>
            throw TestFailure('must not create an HTTP client'),
      );

      expect(prefs, same(TranslationPrefs.defaults));
      expect(prefs.apiKey, isEmpty);
      expect(service.isConfigured(prefs), isFalse);
      await expectLater(
        service.translateOnce(
          'private message',
          prefs: prefs,
          uiLanguageCode: 'zh',
        ),
        throwsStateError,
      );
      await expectLater(
        service.testConnection(prefs: prefs, uiLanguageCode: 'zh'),
        throwsStateError,
      );

      await dao.saveTranslation(
        TranslationPrefs(
          engine: TranslationEngineId.deepL,
          apiKey: 'test-key',
          deepLPro: prefs.deepLPro,
        ),
      );
      expect(service.isConfigured(await dao.loadTranslation()), isTrue);
    },
  );

  test('DeepL settings preserve Pro mode and trim the API key', () async {
    final db = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final prefs = db.preferencesDao;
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
  });

  test(
    'strict defaults apply only to unset settings with an override',
    () async {
      final db = GlobalDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = db.preferencesDao;
      Future<int> limit() => prefs.readSetting(
        'limit',
        decode: int.tryParse,
        defaultValue: 10,
        strictDefaultValue: 0,
      );
      expect(await limit(), 10);
      await prefs.setStrictSecurity(true);
      expect(await limit(), 0);
      expect(await prefs.readBool('unchanged', defaultValue: true), isTrue);
      await prefs.setString('limit', '5');
      expect(await limit(), 5);
      await prefs.setStrictSecurity(false);
      expect(await limit(), 5);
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
