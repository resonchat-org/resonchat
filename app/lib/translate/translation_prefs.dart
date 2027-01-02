// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:uuid/validation.dart';

import 'package:resonchat/translate/translation_engine.dart';

class TranslationPrefs {
  const TranslationPrefs({
    required this.engine,
    this.baseUrl = '',
    this.model = '',
    required this.apiKey,
    required this.deepLPro,
    this.revision = 'legacy',
  });

  final TranslationEngineId engine;
  final String baseUrl;
  final String model;
  final String apiKey;

  /// When true, DeepL uses `api.deepl.com` instead of `api-free.deepl.com`.
  final bool deepLPro;

  /// Local consent is bound to this identifier, never to the credentials.
  final String revision;

  static bool isValidRevision(String value) =>
      value == defaults.revision ||
      UuidValidation.isValidUUID(fromString: value);

  static const defaults = TranslationPrefs(
    engine: TranslationEngineId.deepL,
    apiKey: '',
    deepLPro: false,
  );
}

/// A chat can suppress the prompt, or opt in for exactly one configuration.
class ChatTranslationChoice {
  const ChatTranslationChoice.ask() : isHidden = false, enabledRevision = null;
  const ChatTranslationChoice.hidden()
    : isHidden = true,
      enabledRevision = null;
  const ChatTranslationChoice.enabled(String revision)
    : isHidden = false,
      enabledRevision = revision;

  final bool isHidden;
  final String? enabledRevision;
}
