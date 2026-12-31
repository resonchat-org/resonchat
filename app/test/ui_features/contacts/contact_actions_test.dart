// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/rooms.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_features/accounts/account_action_picker.dart';
import 'package:resonchat/ui_features/contacts/contact_actions.dart';
import 'package:resonchat/ui_features/contacts/contacts_tiles.dart';

class _Matrix extends Fake implements MatrixSession {
  @override
  late final rooms = MatrixRooms(this);
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@me:test'),
  );
}

class _Service extends Fake implements XmppService {
  final hosts = <Completer<String?>>[];
  @override
  Future<String?> discoverMucServiceHost() {
    final host = Completer<String?>();
    hosts.add(host);
    return host.future;
  }
}

class _Xmpp extends Fake implements XmppSession {
  _Xmpp(String id)
    : account = StoredAccount(id: id, config: XmppConfig('$id@test', '', null));
  @override
  final StoredAccount account;
  @override
  late final rooms = XmppRooms(this);
  @override
  final _Service xmpp = _Service();
}

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);
  @override
  List<StoredAccount> get accounts =>
      sessions.map((s) => s.account).whereType<StoredAccount>().toList();
  @override
  AccountSession? session(String id) =>
      sessions.where((s) => s.account.id == id).firstOrNull;
  @override
  final List<AccountSession> sessions = <AccountSession>[
    _Matrix(),
    _Xmpp('one'),
    _Xmpp('two'),
  ];
}

Future<AppLocalizations> _openActions(WidgetTester tester, bool mobile) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: mobile
              ? Consumer(
                  builder: (context, ref, _) => TextButton(
                    onPressed: () => showNewChatSheet(context, ref),
                    child: const Text('Open'),
                  ),
                )
              : IdleContactsList(
                  contacts: const [],
                  bookmarkCount: 0,
                  onAddContact: () {},
                ),
        ),
      ),
    ),
  );
  if (mobile) await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return tester.element(find.byType(Scaffold).first).l10n;
}

void main() {
  testWidgets(
    'channel addresses follow account changes and respect manual edits',
    (tester) async {
      final hub = _Hub();
      installAccountHub(hub);
      final hosts = (hub.session('one') as _Xmpp).xmpp.hosts;
      final l = await _openActions(tester, false);
      await tester.tap(find.textContaining(l.createPublicChannel));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      final address = tester.widget<TextField>(fields.last).controller!;
      Future<void> select(String id) async {
        tester
            .widget<AccountActionPicker>(find.byType(AccountActionPicker))
            .onChanged(id);
        await tester.pumpAndSettle();
      }

      await select('one');
      await select('m');
      expect(address.text, matches(RegExp(r'^#[a-z]{5,8}:test$')));
      await select('one');
      hosts.first.complete('stale.test');
      await tester.pumpAndSettle();
      expect(address.text, isEmpty);
      hosts.last.complete('conference.test');
      await tester.pumpAndSettle();
      expect(address.text, matches(RegExp(r'^[a-z]{5,8}@conference\.test$')));
      expect(find.text(l.publicChannelNotice), findsOneWidget);
      FilledButton create() =>
          tester.widget(find.widgetWithText(FilledButton, l.create));
      await tester.enterText(fields.first, '  ');
      await tester.pump();
      expect(create().onPressed, isNotNull);
      await tester.enterText(fields.first, 'News');
      await tester.pump();
      expect(create().onPressed, isNotNull);
      await select('m');
      await select('one');
      await tester.enterText(fields.last, 'custom@conference.test');
      hosts.last.complete('late.test');
      await tester.pumpAndSettle();
      expect(address.text, 'custom@conference.test');
    },
  );

  for (final mobile in [false, true]) {
    testWidgets('create channel from a Matrix-only account (mobile: $mobile)', (
      tester,
    ) async {
      installAccountHub(
        _Hub()..sessions.removeWhere((session) => session is! MatrixSession),
      );
      final l = await _openActions(tester, mobile);
      expect(find.text(l.noteToSelf), findsNothing);
      expect(find.byIcon(Icons.link), findsNothing);
      expect(find.textContaining(l.matrixCreateGroup), findsOneWidget);
      await tester.tap(find.textContaining(l.createPublicChannel));
      await tester.pumpAndSettle();
      expect(find.text(l.publicChannelNotice), findsOneWidget);
      final fields = find.byType(TextField);
      final address = tester.widget<TextField>(fields.last).controller!;
      expect(address.text, matches(RegExp(r'^#[a-z]{5,8}:test$')));
      final suggested = address.text;
      FilledButton create() =>
          tester.widget(find.widgetWithText(FilledButton, l.create));
      expect(create().onPressed, isNotNull);
      await tester.enterText(fields.first, 'News');
      await tester.pump();
      expect(address.text, suggested);
      expect(create().onPressed, isNotNull);
      await tester.enterText(fields.last, '#news:other.org');
      await tester.pump();
      expect(create().onPressed, isNull);
      await tester.enterText(fields.last, 'news');
      await tester.pump();
      expect(create().onPressed, isNotNull);
      expect(find.text('#news:test'), findsOneWidget);
    });

    testWidgets('one discovery entry for mixed accounts (mobile: $mobile)', (
      tester,
    ) async {
      installAccountHub(_Hub());
      final l = await _openActions(tester, mobile);
      expect(find.text(l.discoverChannels), findsOneWidget);
      expect(find.textContaining(l.matrixSpaces), findsNothing);
      expect(find.textContaining(l.createPublicChannel), findsOneWidget);
      if (mobile) {
        expect(find.textContaining(l.noteToSelf), findsOneWidget);
        await tester.tap(find.text(l.noteToSelf));
        await tester.pumpAndSettle();
        expect(find.text('one@test'), findsOneWidget);
        expect(find.text('two@test'), findsOneWidget);
        expect(find.text('@me:test'), findsNothing);
      }
    });
  }
}
