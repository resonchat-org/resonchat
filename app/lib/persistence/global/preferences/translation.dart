// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';

const prefTranslationEngineKey = 'pref_translation_engine';
const prefTranslationBaseUrlKey = 'pref_translation_base_url';
const prefTranslationApiKeyKey = 'pref_translation_api_key';
const prefTranslationModelKey = 'pref_translation_model';
const prefTranslationDeepLProKey = 'pref_translation_deepl_pro';
const prefTranslationRevisionKey = 'pref_translation_revision';

Map<String, String> _settings(TranslationPrefs value) => {
  prefTranslationEngineKey: value.engine.stored,
  prefTranslationBaseUrlKey: value.baseUrl.trim(),
  prefTranslationApiKeyKey: value.apiKey.trim(),
  prefTranslationModelKey: value.engine.isOpenAi ? value.model.trim() : '',
  prefTranslationDeepLProKey: value.deepLPro ? '1' : '0',
};

final _translationKeys = [
  ..._settings(TranslationPrefs.defaults).keys,
  prefTranslationRevisionKey,
];
const _sameSettings = MapEquality<String, String>();

TranslationPrefs _decode(Map<String, String> fields) {
  final engine = TranslationEngineIdX.tryParse(
    fields[prefTranslationEngineKey],
  );
  // Credentials are only valid for a recognized saved service.
  if (engine == null) return TranslationPrefs.defaults;
  return TranslationPrefs(
    engine: engine,
    baseUrl: fields[prefTranslationBaseUrlKey] ?? '',
    apiKey: fields[prefTranslationApiKeyKey] ?? '',
    model: engine.isOpenAi ? fields[prefTranslationModelKey] ?? '' : '',
    deepLPro: fields[prefTranslationDeepLProKey] == '1',
    revision:
        fields[prefTranslationRevisionKey] ??
        TranslationPrefs.defaults.revision,
  );
}

Map<String, String> _fields(List<Pref> rows) => {
  for (final row in rows) row.key: row.value,
};

extension TranslationSettings on PreferencesDao {
  Selectable<Pref> get _translationRows =>
      select(attachedDatabase.prefs)
        ..where((p) => p.key.isIn(_translationKeys));

  Future<void> saveTranslation(TranslationPrefs value) => transaction(() async {
    final stored = _fields(await _translationRows.get());
    final previous = _decode(stored);
    final next = _settings(value);
    // Never reuse a caller-supplied revision, even after restoring old settings.
    if (!_sameSettings.equals(_settings(previous), next) ||
        !TranslationPrefs.isValidRevision(previous.revision)) {
      next[prefTranslationRevisionKey] = const Uuid().v4();
    }
    for (final entry in next.entries) {
      if (stored[entry.key] != entry.value) {
        await setString(entry.key, entry.value);
      }
    }
  });

  Future<TranslationPrefs> loadTranslation() async =>
      _decode(_fields(await _translationRows.get()));

  Stream<TranslationPrefs> watchTranslation() => _translationRows
      .watch()
      .map((rows) => _decode(_fields(rows)))
      .distinct(
        (a, b) =>
            a.revision == b.revision &&
            _sameSettings.equals(_settings(a), _settings(b)),
      );
}
