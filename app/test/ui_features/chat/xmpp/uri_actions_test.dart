// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show XmppUri;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/contacts.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/ui_core/navigation/external_input.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';
import 'package:resonchat/ui_features/chat/xmpp/uri_actions.dart';
import 'package:resonchat/ui_features/qr/qr_scan_result.dart';

const _peer = 'alice@example.org';
const _link = 'xmpp:$_peer?message;body=%20first%0Asecond%20';

class _Contacts extends Fake implements XmppContacts {
  _Contacts(this.accountId);
  final String accountId;
  final opened = <String>[];
  Future<OpenChatResult>? result;

  @override
  Future<OpenChatResult> startChat(String raw) async {
    opened.add(raw);
    return result ??
        OpenChatResult(
          chatKey: ChatRef(accountId: accountId, conversationId: raw).key,
        );
  }
}

class _Session extends Fake implements XmppSession {
  _Session(String id)
    : account = StoredAccount(
        id: id,
        config: XmppConfig('$id@example.org', '', null),
      ),
      contacts = _Contacts(id);
  @override
  StoredAccount account;
  @override
  final _Contacts contacts;
}

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);

  final active = {'work': _Session('work')};
  @override
  List<StoredAccount> get accounts => [
    for (final s in active.values) s.account,
  ];
  @override
  XmppSession? session(String id) => active[id];
}

Future<BuildContext> _mount(WidgetTester tester, _Hub hub) async {
  installAccountHub(hub);
  addTearDown(closeAccountHub);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: Text('home')),
      routes: {
        '/chat': (context) {
          final args =
              ModalRoute.of(context)!.settings.arguments as OpenChatArgs;
          return Scaffold(body: Text(args.chatKey));
        },
      },
    ),
  );
  return tester.element(find.text('home'));
}

void main() {
  tearDown(() => sharedDraft.value = null);

  test(
    'external parser accepts XMPP message links and rejects unknown types',
    () {
      final link = parseExternalLink(
        'xmpp:alice@example.org?message;body=hello%20from%20Android',
      );
      expect(link, isA<XmppUri>());
      expect((link! as XmppUri).body, 'hello from Android');
      expect(parseExternalLink('xmpp:alice@example.org?not-a-handler'), isNull);
      expect(parseExternalLink('mailto:alice@example.org'), isNull);
      expect(
        parseExternalLink('matrix:u/alice:example.org'),
        isA<MatrixLink>(),
      );
    },
  );

  test('URI body is only prefilled for message and keeps newlines', () {
    final uri = XmppUri.tryParse(
      'xmpp:alice@example.org?message;body=first%0Asecond%20line',
    )!;
    expect(xmppUriBody(uri), 'first\nsecond line');
    expect(
      xmppUriBody(XmppUri.tryParse('xmpp:$_peer?roster;body=ignored')!),
      isNull,
    );
  });

  test('URI body limit is inclusive and counts UTF-8 bytes', () {
    String? prefill(String body) => xmppUriBody(
      XmppUri.tryParse(
        'xmpp:$_peer?message;body=${Uri.encodeComponent(body)}',
      )!,
    );
    final exact = '🌏' * (64 * 1024 ~/ 4);
    expect(prefill(exact), exact);
    expect(prefill('${exact}x')?.length, isNull);
    expect(prefill('x' * (64 * 1024 + 1)), isNull);
    expect(prefill(''), isNull);
  });

  testWidgets(
    'app links dispatch initial and warm events once, as drafts only',
    (tester) async {
      final hub = _Hub();
      final context = await _mount(tester, hub);
      late MockStreamHandlerEventSink links;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        shareChannel,
        (_) async => null,
      );
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('com.llfbandit.app_links/events'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            links = sink;
            links.success(_link);
          },
        ),
      );
      final input = ExternalInput(context);
      addTearDown(input.dispose);
      await tester.pumpAndSettle();
      final draft = sharedDraft.value!;
      expect(
        draft.key,
        const ChatRef(accountId: 'work', conversationId: _peer).key,
      );
      expect(find.text(draft.key), findsOneWidget);
      expect(draft.text, ' first\nsecond ');
      expect(draft.files, isEmpty);
      expect(draft.source, SharedDraftSource.xmppUri);
      sharedDraft.value = null;

      links.success('xmpp:bob@example.org?message;body=warm');
      await tester.pumpAndSettle();
      expect(hub.active['work']!.contacts.opened, [_peer, 'bob@example.org']);
      expect(sharedDraft.value?.text, 'warm');
      expect(find.text(sharedDraft.value!.key), findsOneWidget);
      await closeAccountHub();
      expect(sharedDraft.value, isNull);
    },
  );

  testWidgets('in-chat link keeps the originating XMPP account', (
    tester,
  ) async {
    final hub = _Hub();
    hub.active['home'] = _Session('home');
    hub.visibility.show(
      const ChatRef(accountId: 'home', conversationId: 'bob@example.org').key,
      atLatest: true,
    );
    final context = await _mount(tester, hub);
    await activateMessageLink(context, _link);
    await tester.pumpAndSettle();
    expect(hub.active['work']!.contacts.opened, isEmpty);
    expect(
      sharedDraft.value?.key,
      const ChatRef(accountId: 'home', conversationId: _peer).key,
    );
    expect(sharedDraft.value?.text, ' first\nsecond ');
  });

  testWidgets('a stale account picker cannot select a replacement session', (
    tester,
  ) async {
    final hub = _Hub();
    hub.active['home'] = _Session('home');
    final context = await _mount(tester, hub);
    final opening = handleXmppUri(context, XmppUri.tryParse(_link)!);
    await tester.pumpAndSettle();
    hub.active['home'] = _Session('home');
    await tester.tap(find.text('home@example.org'));
    await tester.pumpAndSettle();
    await opening;
    expect(hub.active['home']!.contacts.opened, isEmpty);
    expect(find.text('home'), findsOneWidget);
    expect(sharedDraft.value, isNull);
  });

  testWidgets(
    'scan honors the selected account and preserves a pending share',
    (tester) async {
      final hub = _Hub();
      hub.active['home'] = _Session('home');
      final context = await _mount(tester, hub);
      const pending = SharedDraft(key: 'existing', text: 'keep me', files: []);
      sharedDraft.value = pending;
      await handleQrScanResult(context, _link, accountId: 'home');
      await tester.pumpAndSettle();
      expect(hub.active['work']!.contacts.opened, isEmpty);
      expect(hub.active['home']!.contacts.opened, [_peer]);
      expect(
        find.text(const ChatRef(accountId: 'home', conversationId: _peer).key),
        findsOneWidget,
      );
      expect(sharedDraft.value, same(pending));
      expect(pending.source, SharedDraftSource.share);
    },
  );

  testWidgets(
    'rejects wrong account or peer keys before opening or prefilling',
    (tester) async {
      final hub = _Hub();
      final context = await _mount(tester, hub);
      for (final ref in const [
        ChatRef(accountId: 'other', conversationId: _peer),
        ChatRef(accountId: 'work', conversationId: 'other@example.org'),
      ]) {
        hub.active['work']!.contacts.result = Future.value(
          OpenChatResult(chatKey: ref.key),
        );
        await handleXmppUri(context, XmppUri.tryParse(_link)!);
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget);
        expect(sharedDraft.value, isNull);
      }
    },
  );

  testWidgets(
    'replacing an account while resolving a link cancels the hand-off',
    (tester) async {
      final hub = _Hub();
      final context = await _mount(tester, hub);
      final result = Completer<OpenChatResult>();
      final contacts = hub.active['work']!.contacts..result = result.future;
      final opening = handleXmppUri(context, XmppUri.tryParse(_link)!);
      await tester.pump();
      expect(contacts.opened, [_peer]);
      hub.active['work'] = _Session('work');
      result.complete(
        OpenChatResult(
          chatKey: const ChatRef(accountId: 'work', conversationId: _peer).key,
        ),
      );
      await opening;
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      expect(sharedDraft.value, isNull);
    },
  );
}
