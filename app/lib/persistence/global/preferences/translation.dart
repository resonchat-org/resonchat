// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';

const prefTranslationEngineKey = 'pref_translation_engine';
const prefTranslationBaseUrlKey = 'pref_translation_base_url';
const prefTranslationApiKeyKey = 'pref_translation_api_key';
const prefTranslationDeepLProKey = 'pref_translation_deepl_pro';

extension TranslationSettings on PreferencesDao {
  Future<void> saveTranslation(TranslationPrefs value) => transaction(() async {
    await setString(prefTranslationEngineKey, value.engine.stored);
    await setString(prefTranslationBaseUrlKey, value.baseUrl.trim());
    await setString(prefTranslationApiKeyKey, value.apiKey.trim());
    await setString(prefTranslationDeepLProKey, value.deepLPro ? '1' : '0');
  });

  Future<TranslationPrefs> loadTranslation() => transaction(
    () async => TranslationPrefs(
      engine:
          TranslationEngineIdX.tryParse(
            await getString(prefTranslationEngineKey),
          ) ??
          TranslationPrefs.defaults.engine,
      baseUrl: await getString(prefTranslationBaseUrlKey) ?? '',
      apiKey: await getString(prefTranslationApiKeyKey) ?? '',
      deepLPro: await getString(prefTranslationDeepLProKey) == '1',
    ),
  );
}
