// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/translatable_text.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_service.dart';

/// The wire text and, for translated messages, the caption kept locally.
class OutgoingText {
  const OutgoingText(this.text, {this.failure, this.original});
  final String text;
  final String? failure;
  final ({String body, String lang, String sourceLang, String engine})?
  original;

  Future<void> saveOriginal(
    AccountDatabase db,
    String conversationId,
    String eventId,
  ) async {
    final row = original;
    if (row == null) return;
    await db.translationsDao.replaceMessageTranslations(
      chatJid: conversationId,
      stanzaId: eventId,
      rows: [row],
    );
  }
}

extension OutgoingTranslation on TranslationService {
  Future<OutgoingText> prepareOutgoingText(
    AccountDatabase db,
    String conversationId,
    String text,
    AppLocalizations l10n,
  ) async {
    if (!isTranslatableText(text)) return OutgoingText(text);
    final lang = await db.translationsDao.chatAutoTranslate(conversationId);
    if (lang == null || lang.isEmpty) return OutgoingText(text);
    final prefs = await globalDatabase.preferencesDao.loadTranslation();
    if (!isConfigured(prefs)) {
      return OutgoingText(text, failure: l10n.translationNotConfigured);
    }
    try {
      final result = await translateTo(text, prefs: prefs, targetLang: lang);
      return OutgoingText(
        result.text,
        original: (
          lang: kLocalOriginalLang,
          body: text,
          sourceLang: languageTag(result.detectedSource) ?? '',
          engine: prefs.engine.stored,
        ),
      );
    } catch (error) {
      return OutgoingText(text, failure: l10n.translationFailed('$error'));
    }
  }
}
