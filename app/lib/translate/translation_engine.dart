// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Which translation backend to use.
enum TranslationEngineId {
  deepL,
  libreTranslate,
  offlineTranslator,
  openAiChatCompletions,
  openAiResponses,
}

extension TranslationEngineIdX on TranslationEngineId {
  bool get isOpenAi =>
      this == TranslationEngineId.openAiChatCompletions ||
      this == TranslationEngineId.openAiResponses;

  String get stored => switch (this) {
    TranslationEngineId.deepL => 'deepl',
    TranslationEngineId.libreTranslate => 'libretranslate',
    TranslationEngineId.offlineTranslator => 'offline_translator',
    TranslationEngineId.openAiChatCompletions => 'openai_chat_completions',
    TranslationEngineId.openAiResponses => 'openai_responses',
  };

  static TranslationEngineId? tryParse(String? raw) {
    switch (raw) {
      case 'libretranslate':
        return TranslationEngineId.libreTranslate;
      case 'deepl':
        return TranslationEngineId.deepL;
      case 'offline_translator':
        return TranslationEngineId.offlineTranslator;
      case 'openai_chat_completions':
        return TranslationEngineId.openAiChatCompletions;
      case 'openai_responses':
        return TranslationEngineId.openAiResponses;
      default:
        return null;
    }
  }
}

class TranslationResult {
  const TranslationResult({required this.text, this.detectedSource});

  final String text;
  final String? detectedSource;
}

/// A local or remote translation backend.
abstract class TranslationEngine {
  TranslationEngineId get id;

  /// Translates [text] into [targetLang] (engine-specific code, e.g. `zh` / `ZH`).
  Future<TranslationResult> translate({
    required String text,
    required String targetLang,
    String sourceLang = 'auto',
  });

  /// Lightweight reachability check (translate a fixed string).
  Future<void> testConnection({required String targetLang});
}
