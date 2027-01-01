// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:http/http.dart' as http;

import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/translate/deepl_engine.dart';
import 'package:resonchat/translate/local_model_engine.dart';
import 'package:resonchat/translate/local_translation.dart';
import 'package:resonchat/translate/offline_translator_engine.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';

/// Builds an engine from prefs and runs translate / test.
class TranslationService {
  TranslationService({
    http.Client Function()? clientFactory,
    LocalModelEngine? local,
  }) : _clientFactory = clientFactory ?? appNetwork.createHttpClient,
       _local = local ?? localModelEngine;

  final http.Client Function() _clientFactory;
  final LocalModelEngine? _local;

  /// Whether prefs look usable enough to attempt a request.
  bool isConfigured(TranslationPrefs prefs) {
    return switch (prefs.engine) {
      TranslationEngineId.deepL => prefs.apiKey.trim().isNotEmpty,
      TranslationEngineId.offlineTranslator => offlineTranslatorSupported,
      // Which models are needed is only known after detecting the source.
      TranslationEngineId.localModel => _local != null,
    };
  }

  String targetCode(TranslationPrefs prefs, String uiLanguageCode) {
    return prefs.engine == TranslationEngineId.deepL
        ? DeepLEngine.normalizeTarget(uiLanguageCode)
        : uiLanguageCode.split(RegExp(r'[-_]')).first.toLowerCase();
  }

  /// Translate [text] into [targetLang] and close the client for this call.
  ///
  /// [targetLang] is an ISO 639 tag (`zh`, `en`). DeepL's uppercase form is
  /// applied inside the engine.
  Future<TranslationResult> translateTo(
    String text, {
    required TranslationPrefs prefs,
    required String targetLang,
    String sourceLang = 'auto',
  }) async {
    if (!isConfigured(prefs)) {
      throw StateError('translation_not_configured');
    }
    final target = targetLang.trim();
    if (target.isEmpty) {
      throw StateError('translation_target_empty');
    }
    http.Client? client;
    try {
      final engine = switch (prefs.engine) {
        TranslationEngineId.localModel => _local!,
        TranslationEngineId.offlineTranslator => OfflineTranslatorEngine(),
        TranslationEngineId.deepL => DeepLEngine(
          apiKey: prefs.apiKey,
          pro: prefs.deepLPro,
          client: client = _clientFactory(),
        ),
      };
      return await engine.translate(
        text: text,
        targetLang: target,
        sourceLang: sourceLang,
      );
    } finally {
      client?.close();
    }
  }

  /// Translate and close the HTTP client created for this call.
  ///
  /// The target is the UI language.
  Future<TranslationResult> translateOnce(
    String text, {
    required TranslationPrefs prefs,
    required String uiLanguageCode,
  }) {
    return translateTo(
      text,
      prefs: prefs,
      targetLang: targetCode(prefs, uiLanguageCode),
    );
  }

  Future<void> testConnection({
    required TranslationPrefs prefs,
    required String uiLanguageCode,
  }) async {
    if (prefs.engine == TranslationEngineId.localModel && _local != null) {
      return _local.testConnection(
        targetLang: targetCode(prefs, uiLanguageCode),
      );
    }
    await translateOnce('Hello', prefs: prefs, uiLanguageCode: uiLanguageCode);
  }
}

final translationService = TranslationService();
