// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/translate/translation_engine.dart';

class TranslationPrefs {
  const TranslationPrefs({
    required this.engine,
    required this.baseUrl,
    required this.apiKey,
    required this.deepLPro,
  });

  final TranslationEngineId engine;
  final String baseUrl;
  final String apiKey;

  /// When true, DeepL uses `api.deepl.com` instead of `api-free.deepl.com`.
  final bool deepLPro;

  static const defaults = TranslationPrefs(
    engine: TranslationEngineId.libreTranslate,
    baseUrl: '',
    apiKey: '',
    deepLPro: false,
  );
}
