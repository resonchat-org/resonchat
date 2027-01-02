// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// LibreTranslate-compatible HTTP API (self-hosted).

import 'package:http/http.dart' as http;

import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_http.dart';

class LibreTranslateEngine implements TranslationEngine {
  LibreTranslateEngine({required this.baseUrl, this.apiKey = '', this.client});

  final String baseUrl;
  final String apiKey;
  final http.Client? client;

  @override
  TranslationEngineId get id => TranslationEngineId.libreTranslate;

  Uri _uri(String path) {
    final root = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (root.isEmpty) {
      throw StateError('LibreTranslate base URL is not configured');
    }
    final uri = Uri.tryParse('$root$path');
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        !['http', 'https'].contains(uri.scheme)) {
      throw StateError('Invalid LibreTranslate URL');
    }
    return uri;
  }

  @override
  Future<TranslationResult> translate({
    required String text,
    required String targetLang,
    String sourceLang = 'auto',
  }) async {
    final body = <String, Object>{
      'q': text,
      'source': sourceLang.isEmpty ? 'auto' : sourceLang,
      'target': targetLang,
      'format': 'text',
    };
    if (apiKey.trim().isNotEmpty) {
      body['api_key'] = apiKey.trim();
    }

    final json = await postTranslation(
      service: 'LibreTranslate',
      endpoint: _uri('/translate'),
      client: client,
      body: body,
    );
    final translated = json['translatedText'];
    if (translated is! String || translated.trim().isEmpty) {
      throw StateError('LibreTranslate: empty translation');
    }
    return TranslationResult(text: translated);
  }

  @override
  Future<void> testConnection({required String targetLang}) async {
    await translate(text: 'Hello', targetLang: targetLang);
  }
}
