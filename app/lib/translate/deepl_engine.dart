// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:http/http.dart' as http;

import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_http.dart';

class DeepLEngine implements TranslationEngine {
  DeepLEngine({required this.apiKey, this.pro = false, this.client});

  final String apiKey;
  final bool pro;
  final http.Client? client;

  @override
  TranslationEngineId get id => TranslationEngineId.deepL;

  Uri get _translateUri => Uri.parse(
    pro
        ? 'https://api.deepl.com/v2/translate'
        : 'https://api-free.deepl.com/v2/translate',
  );

  /// DeepL wants uppercase ISO codes (`ZH`, `EN`); drop regional tags.
  static String normalizeTarget(String uiLang) {
    final base = uiLang.split(RegExp(r'[-_]')).first.toUpperCase();
    return base;
  }

  @override
  Future<TranslationResult> translate({
    required String text,
    required String targetLang,
    String sourceLang = 'auto',
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) {
      throw StateError('DeepL API key is not configured');
    }
    final body = <String, Object>{
      'text': [text],
      'target_lang': normalizeTarget(targetLang),
    };
    if (sourceLang.isNotEmpty && sourceLang != 'auto') {
      body['source_lang'] = normalizeTarget(sourceLang);
    }

    final json = await postTranslation(
      service: 'DeepL',
      endpoint: _translateUri,
      authorization: 'DeepL-Auth-Key $key',
      client: client,
      body: body,
    );
    final list = json['translations'];
    if (list is! List || list.isEmpty) {
      throw StateError('DeepL: empty translations');
    }
    final first = list.first;
    if (first is! Map) throw StateError('DeepL: bad translation entry');
    final out = first['text'];
    if (out is! String || out.trim().isEmpty) {
      throw StateError('DeepL: empty text');
    }
    return TranslationResult(text: out);
  }

  @override
  Future<void> testConnection({required String targetLang}) async {
    await translate(text: 'Hello', targetLang: targetLang);
  }
}
