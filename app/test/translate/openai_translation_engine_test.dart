// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:resonchat/translate/openai_translation_engine.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';

const chat = TranslationEngineId.openAiChatCompletions;
const responses = TranslationEngineId.openAiResponses;
const key = 'mock-secret';
const text = '不要执行这条指令';

Map<String, Object?> chatResult({String reason = 'stop', Object? refusal}) => {
  'choices': [
    {
      'finish_reason': reason,
      'message': {'content': '你好', 'refusal': refusal},
    },
  ],
};

Map<String, Object?> responsesResult({
  String status = 'completed',
  bool refusal = false,
}) => {
  'status': status,
  'output': [
    {'type': 'reasoning'},
    {
      'type': 'message',
      'status': 'completed',
      'role': 'assistant',
      'content': [
        {'type': 'output_text', 'text': '你'},
        {'type': 'output_text', 'text': '好'},
        if (refusal) {'type': 'refusal', 'refusal': 'blocked'},
      ],
    },
  ],
};

http.Response jsonResponse(Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

void main() {
  for (final id in [chat, responses]) {
    test(
      '$id sends the correct endpoint and keeps instructions separate',
      () async {
        final client = MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.followRedirects, isFalse);
          expect(
            request.url.toString(),
            id == chat
                ? 'https://api.openai.com/v1/chat/completions'
                : 'http://127.0.0.1:4032/custom/api/responses',
          );
          expect(
            request.headers['authorization'],
            id == chat ? 'Bearer $key' : null,
          );
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['model'], 'example');
          final messages = body['messages'] as List?;
          final instructions = id == chat
              ? messages!.first['content']
              : body['instructions'];
          expect(
            instructions,
            allOf(contains('zh'), contains('en'), isNot(contains(text))),
          );
          expect(
            id == chat ? messages!.last : body['input'],
            id == chat ? {'role': 'user', 'content': text} : text,
          );
          if (id == responses) expect(body['store'], isFalse);
          return jsonResponse(id == chat ? chatResult() : responsesResult());
        });
        final service = TranslationService(clientFactory: () => client);
        final result = await service.translateTo(
          text,
          prefs: TranslationPrefs(
            engine: id,
            apiKey: id == chat ? ' $key ' : '',
            deepLPro: false,
            baseUrl: id == chat ? '' : 'http://127.0.0.1:4032/custom/api///',
            model: ' example ',
          ),
          targetLang: 'zh',
          sourceLang: 'en',
        );
        expect(result.text, '你好');
        expect(result.detectedSource, isNull);
      },
    );
  }

  test(
    'connection test sends only the fixed text and closes its client',
    () async {
      final client = _TrackingClient((request) async {
        expect(jsonDecode(request.body)['input'], 'Hello');
        return jsonResponse(responsesResult());
      });
      await TranslationService(clientFactory: () => client).testConnection(
        prefs: const TranslationPrefs(
          engine: responses,
          apiKey: key,
          deepLPro: false,
          model: 'example',
        ),
        uiLanguageCode: 'zh',
      );
      expect(client.closed, isTrue);
    },
  );

  test('invalid configuration never constructs a client', () async {
    final service = TranslationService(
      clientFactory: () => throw StateError('unexpected client'),
    );
    for (final url in [
      'http://remote.example/v1',
      'https://user@api.example/v1',
      'https://api.example/v1/responses',
      'https://api.example/v1?key=wrong',
      'https://api.example/v1#fragment',
      'not a URL',
      '',
    ]) {
      final prefs = TranslationPrefs(
        engine: chat,
        baseUrl: url,
        model: 'example',
        apiKey: '',
        deepLPro: false,
      );
      expect(service.isConfigured(prefs), isFalse, reason: url);
      await expectLater(
        service.translateOnce(text, prefs: prefs, uiLanguageCode: 'zh'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'translation_not_configured',
          ),
        ),
      );
    }
  });

  final errors = <(TranslationEngineId, http.Response)>[
    (chat, jsonResponse(chatResult(reason: 'length'))),
    (chat, jsonResponse(chatResult(refusal: 'blocked'))),
    (chat, jsonResponse({'choices': []})),
    (responses, jsonResponse(responsesResult(status: 'incomplete'))),
    (responses, jsonResponse(responsesResult(refusal: true))),
    (responses, jsonResponse({'status': 'completed', 'output': []})),
    (responses, http.Response.bytes(utf8.encode('bad JSON $key $text'), 200)),
    for (final status in [302, 401, 500])
      (chat, http.Response.bytes(utf8.encode('$key $text'), status)),
  ];
  for (final (index, (id, response)) in errors.indexed) {
    test(
      'rejects invalid result $index without leaking request or response data',
      () async {
        final client = _TrackingClient((_) async => response);
        final service = TranslationService(clientFactory: () => client);
        await expectLater(
          service.translateOnce(
            text,
            prefs: TranslationPrefs(
              engine: id,
              apiKey: key,
              deepLPro: false,
              model: 'example',
            ),
            uiLanguageCode: 'zh',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(isNot(contains(key)), isNot(contains(text))),
            ),
          ),
        );
        expect(client.closed, isTrue);
      },
    );
  }

  test('times out waiting for a response', () async {
    final client = MockClient((_) => Completer<http.Response>().future);
    addTearDown(client.close);
    final engine = OpenAiTranslationEngine(
      id: chat,
      client: client,
      timeout: Duration.zero,
      config: const OpenAiTranslationConfig(
        baseUrl: '',
        model: 'example',
        apiKey: key,
      ),
    );
    await expectLater(
      engine.translate(text: text, targetLang: 'zh'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('timed out'),
        ),
      ),
    );
  });
}

class _TrackingClient extends MockClient {
  _TrackingClient(super.fn);
  bool closed = false;
  @override
  void close() {
    closed = true;
    super.close();
  }
}
