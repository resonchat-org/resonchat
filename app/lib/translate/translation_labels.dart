// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/translate/translation_engine.dart';

String translationEngineLabel(AppLocalizations l10n, TranslationEngineId id) =>
    switch (id) {
      TranslationEngineId.deepL => l10n.translationDeepL,
      TranslationEngineId.libreTranslate => l10n.translationLibreTranslate,
      TranslationEngineId.openAiChatCompletions =>
        l10n.translationOpenAiChatCompletions,
      TranslationEngineId.openAiResponses => l10n.translationOpenAiResponses,
      TranslationEngineId.offlineTranslator =>
        l10n.translationOfflineTranslator,
    };
