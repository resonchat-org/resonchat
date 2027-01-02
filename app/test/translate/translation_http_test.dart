// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';

void main() {
  for (final engine in [
    TranslationEngineId.deepL,
    TranslationEngineId.libreTranslate,
  ]) {
    test(
      '$engine suppresses echoed content and malformed translations',
      () async {
        for (final response in [
          http.Response('private-message', 403),
          http.Response('private-message', 200),
          http.Response(
            '{"translatedText":["private-message"],"translations":[{"text":["private-message"]}]}',
            200,
          ),
        ]) {
          final client = MockClient((request) async => response);
          final service = TranslationService(clientFactory: () => client);
          await expectLater(
            service.translateOnce(
              'private-message',
              prefs: TranslationPrefs(
                engine: engine,
                baseUrl: 'https://example.org',
                apiKey: 'test-key',
                deepLPro: false,
              ),
              uiLanguageCode: 'zh',
            ),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'safe error',
                allOf(
                  isNot(contains('private-message')),
                  response.statusCode == 403 ? contains('403') : isNotEmpty,
                ),
              ),
            ),
          );
        }
      },
    );
  }
}
