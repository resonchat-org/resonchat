// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/translate/outgoing_text.dart';
import 'package:resonchat/translate/translation_service.dart';

void main() {
  test(
    'only opted-in chats translate and keep originals per conversation',
    () async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final l10n = lookupAppLocalizations(const Locale('en'));
      var requests = 0;
      final service = TranslationService(
        clientFactory: () => MockClient((request) async {
          requests++;
          expect(jsonDecode(request.body)['target'], 'en');
          return http.Response(
            '{"translatedText":"hello","detectedLanguage":{"language":"zh-Hans"}}',
            200,
          );
        }),
      );
      await prefs.preferencesDao.setString(
        prefTranslationBaseUrlKey,
        'https://translate.example.org',
      );
      for (final id in ['alice@example.org', '!room:example.org']) {
        final plain = await service.prepareOutgoingText(db, id, '你好', l10n);
        expect(plain.text, '你好');
        expect(plain.original, isNull);
        await db.translationsDao.setChatAutoTranslate(chatJid: id, lang: 'en');
        final prepared = await service.prepareOutgoingText(db, id, '你好', l10n);
        expect(prepared.failure, isNull);
        expect(prepared.text, 'hello');
        await prepared.saveOriginal(db, id, 'event');
      }
      expect(requests, 2);
      for (final id in ['alice@example.org', '!room:example.org']) {
        final row =
            (await db.translationsDao.watchMessageTranslations(id).first)
                .single;
        expect(row.body, '你好');
        expect(row.lang, kLocalOriginalLang);
        expect(row.sourceLang, 'zh');
      }
    },
  );
}
