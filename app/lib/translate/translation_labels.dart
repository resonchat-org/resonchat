// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/translate/local_models.dart';
import 'package:resonchat/translate/translation_engine.dart';

String translationEngineLabel(AppLocalizations l10n, TranslationEngineId id) =>
    switch (id) {
      TranslationEngineId.deepL => l10n.translationDeepL,
      TranslationEngineId.offlineTranslator =>
        l10n.translationOfflineTranslator,
      TranslationEngineId.localModel => l10n.translationLocalModel,
    };

String translationFailure(AppLocalizations l10n, Object error) {
  if (error is! LocalModelException) return l10n.translationFailed('$error');
  return switch (error.error) {
    LocalModelError.missing => l10n.translationModelMissing(error.model!.label),
    LocalModelError.corrupt => l10n.translationModelDamaged(error.model!.label),
    LocalModelError.download => l10n.translationModelDownloadFailed,
    LocalModelError.cancelled => l10n.cancel,
    LocalModelError.unsupported => l10n.translationModelUnsupported,
    LocalModelError.unknownLanguage => l10n.translationModelDetectionFailed,
    LocalModelError.inference => l10n.translationModelInferenceFailed,
  };
}
