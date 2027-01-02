// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_features/chat/chat_translations.dart';

class _Service extends TranslationService {
  final calls = <(String, String, Completer<TranslationResult>)>[];

  @override
  Future<TranslationResult> translateOnce(
    String text, {
    required TranslationPrefs prefs,
    required String uiLanguageCode,
  }) {
    final result = Completer<TranslationResult>();
    calls.add((text, uiLanguageCode, result));
    return result.future;
  }

  void finish(int i) => calls[i].$3.complete(TranslationResult(text: '译文$i'));
}

ChatMessage _row(
  String id, {
  String body = 'Hello',
  bool incoming = true,
  bool retracted = false,
  MessageSecurity security = const MessageSecurity.plaintext(),
  bool poll = false,
  String url = '',
  String path = '',
}) => ChatMessage(
  id: id,
  eventId: id,
  conversationId: 'room',
  sender: 'sender',
  timestamp: DateTime(2026),
  body: body,
  incoming: incoming,
  security: security,
  retracted: retracted,
  isPoll: poll,
  mediaUrl: url,
  localPath: path,
  sendStatus: 0,
);

const _prefs = TranslationPrefs(
  engine: TranslationEngineId.libreTranslate,
  apiKey: '',
  deepLPro: false,
  baseUrl: 'https://example.org',
  revision: 'one',
);
const _enabled = ChatTranslationChoice.enabled('one');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Service service;
  late StreamController<TranslationPrefs> settings;
  late ChatTranslations controller;
  late List<ChatTranslationChoice> saves;
  Future<void> flush() => Future<void>.delayed(Duration.zero);
  Future<void> start({
    ChatTranslationChoice choice = _enabled,
    Future<void> Function(ChatTranslationChoice)? save,
  }) async {
    settings = StreamController<TranslationPrefs>();
    service = _Service();
    saves = [];
    controller = ChatTranslations(
      settings: settings.stream,
      choice: Future.value(choice),
      service: service,
      save: save ?? (value) async => saves.add(value),
    );
    addTearDown(settings.close);
    addTearDown(controller.dispose);
    settings.add(_prefs);
    await flush();
  }

  void see(
    List<ChatMessage> rows, {
    String language = 'zh',
    Set<String> existing = const {},
  }) {
    controller.observe(
      rows,
      language: language,
      hasTranslation: existing.contains,
    );
  }

  test('recheck an offer when the interface language changes', () async {
    await start(choice: const ChatTranslationChoice.ask());
    final rows = [_row('a')];
    see(rows);
    expect(controller.bar.state, TranslationBar.offer);
    see(rows, language: 'en');
    expect(controller.bar.state, TranslationBar.idle);
    expect(service.calls, isEmpty);
  });

  test('chats share and release the current UI profile', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = chatLanguageProfileProvider('en');
    final first = container.listen(provider, (_, _) {});
    final second = container.listen(provider, (_, _) {});
    final english = await container.read(provider.future);
    expect(english, isNotNull);
    first.close();
    await container.pump();
    expect(second.read().asData?.value, same(english));
    second.close();
    await container.pump();
    expect(await container.read(provider.future), isNot(same(english)));
    expect(
      await container.read(chatLanguageProfileProvider('zh').future),
      isNull,
    );
  });

  test('profile arrival rechecks the visible text before sending', () async {
    await start(choice: const ChatTranslationChoice.ask());
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = chatLanguageProfileProvider('en');
    container.listen(provider, (_, _) {});
    const foreign = 'Gracias por tu ayuda, hasta mañana.';
    final rows = [
      _row('numeric', body: '12.5'),
      _row('local', body: 'Where are you going this afternoon?'),
      _row('reply', body: '> Good morning\n\n$foreign'),
    ];
    see(rows, language: 'en');
    expect(controller.bar.state, TranslationBar.idle);
    final profile = await container.read(provider.future);
    expect(profile, isNotNull);
    void observe() => controller.observe(
      rows,
      language: 'en',
      profile: profile,
      hasTranslation: (_) => false,
    );
    observe();
    expect(controller.bar.state, TranslationBar.offer);
    expect(service.calls, isEmpty);
    await controller.choose(_enabled);
    observe();
    expect(service.calls.single.$1, foreign);
    expect(service.calls.single.$2, 'en');
  });

  test('numbers neither trigger nor retain an offer', () async {
    await start(choice: const ChatTranslationChoice.ask());
    final number = _row('a', body: '123');
    see([number]);
    expect(controller.bar.state, TranslationBar.idle);
    see([_row('a')]);
    expect(controller.bar.state, TranslationBar.offer);
    see([number]);
    expect(controller.bar.state, TranslationBar.idle);
    expect(service.calls, isEmpty);
  });

  test('automatic translation queues only foreign prose', () async {
    await start();
    see([
      _row('digit', body: '7'),
      _row('number', body: '１２３.４５'),
      _row('quote', body: '> Hello\n\n42'),
      _row('local', body: 'Привет'),
      _row('foreign', body: 'Hello'),
    ], language: 'ru');
    expect(service.calls.single.$1, 'Hello');
    expect(service.calls.single.$2, 'ru');
  });

  test('show original offers cached text only while eligible', () async {
    await start();
    final row = _row('a');
    see([row]);
    service.finish(0);
    await flush();
    await controller.choose(const ChatTranslationChoice.ask());
    see([row]);
    expect(controller.bar.state, TranslationBar.offer);
    see([_row('a', retracted: true)]);
    expect(controller.bar.state, TranslationBar.idle);
    expect(service.calls, hasLength(1));
  });

  test('one eligible incoming message offers without translating; only send the reply', () async {
    await start(choice: const ChatTranslationChoice.ask());
    see(
      [
        _row('mine', incoming: false),
        _row('deleted', retracted: true),
        _row('failed', security: const MessageSecurity.failed()),
        _row('media', url: 'https://example.org/file'),
        _row('local', path: 'file'),
        _row('poll', poll: true),
        _row('mixed', body: 'Hello 你好'),
        _row('quoted', body: '> Hello\n\n你好'),
        _row('translated'),
      ],
      existing: {'translated'},
    );
    expect(controller.bar.state, TranslationBar.idle);
    final reply = _row('reply', body: '> 你好\n\nHello there!');
    see([reply]);
    expect(controller.bar.state, TranslationBar.offer);
    expect(service.calls, isEmpty);
    await controller.choose(_enabled);
    expect(saves.single.enabledRevision, _prefs.revision);
    see([reply]);
    see([reply]);
    expect(service.calls.single.$1, 'Hello there!');
    expect(service.calls.single.$2, 'zh');
  });

  test('hidden survives opening and restore never grants consent', () async {
    await start(choice: const ChatTranslationChoice.hidden());
    see([_row('a')]);
    expect(controller.bar.state, TranslationBar.hidden);
    await controller.choose(const ChatTranslationChoice.ask());
    see([_row('a')]);
    expect(controller.bar.state, TranslationBar.offer);
    expect(service.calls, isEmpty);
  });

  test('a failed consent write cannot start an automatic request', () async {
    await start(
      choice: const ChatTranslationChoice.ask(),
      save: (_) async => throw StateError('unavailable'),
    );
    await expectLater(controller.choose(_enabled), throwsStateError);
    see([_row('a')]);
    expect(controller.enabled, isFalse);
    expect(service.calls, isEmpty);
  });

  test(
    'a pending manual request shares work and survives show original',
    () async {
      await start();
      final a = _row('a');
      final b = _row('b');
      see([a, b]);
      controller.translate(a, a.body, 'zh');
      expect(service.calls, hasLength(2));
      service.finish(1);
      await flush();
      expect(controller.row(b, 'zh').text, '译文1');
      await controller.choose(const ChatTranslationChoice.ask());
      service.finish(0);
      await flush();
      expect(controller.row(a, 'zh').text, '译文0');
      expect(controller.row(b, 'zh').text, isNull);
      await controller.choose(_enabled);
      see([a, b]);
      expect(controller.row(b, 'zh').text, '译文1');
      expect(service.calls, hasLength(2));
    },
  );

  test(
    'two concurrent calls; a viewport change drops unstarted work',
    () async {
      await start();
      final rows = [_row('a'), _row('b'), _row('c')];
      see(rows);
      expect(service.calls, hasLength(2));
      controller.pause();
      service.finish(0);
      await flush();
      expect(service.calls, hasLength(2));
      see(rows);
      expect(service.calls, hasLength(3));
      await controller.choose(const ChatTranslationChoice.hidden());
      service.finish(1);
      service.finish(2);
      await flush();
      await controller.choose(_enabled);
      expect(controller.row(rows[1], 'zh').text, isNull);
      see(rows);
      expect(service.calls, hasLength(5));
    },
  );

  test(
    'edits, retractions, locale and service invalidate stale results',
    () async {
      await start();
      final original = _row('a');
      final edited = _row('a', body: 'Goodbye');
      see([original]);
      service.finish(0);
      await flush();
      expect(controller.row(edited, 'zh').text, isNull);
      expect(controller.row(_row('a', retracted: true), 'zh').text, isNull);
      see([edited]);
      see([_row('zh', body: '你好')], language: 'en');
      service.finish(1);
      await flush();
      expect(controller.row(edited, 'en').text, isNull);
      settings.add(
        const TranslationPrefs(
          engine: TranslationEngineId.libreTranslate,
          apiKey: '',
          deepLPro: false,
          baseUrl: 'https://other.example.org',
          revision: 'two',
        ),
      );
      await flush();
      service.finish(2);
      await flush();
      await controller.choose(_enabled);
      see([edited]);
      expect(controller.bar.state, TranslationBar.offer);
      expect(service.calls, hasLength(3));
    },
  );

  test('automatic failure is grouped and retry is explicit', () async {
    await start();
    final rows = [_row('a'), _row('b')];
    see(rows);
    service.calls.first.$3.completeError(StateError('one'));
    await flush();
    final failure = controller.failure;
    service.calls.last.$3.completeError(StateError('two'));
    await flush();
    expect(failure?.automatic, isTrue);
    expect(controller.failure, failure);
    see(rows);
    expect(service.calls, hasLength(2));
    controller.retry();
    expect(service.calls, hasLength(4));
  });
}
