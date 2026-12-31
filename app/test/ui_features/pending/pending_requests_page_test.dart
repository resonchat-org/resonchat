// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/pending.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/pending/pending_requests_page.dart';
import 'package:resonchat/ui_features/pending/pending_requests_viewmodel.dart';

class _Session extends Fake implements AccountSession {
  _Session(this.account);

  @override
  final StoredAccount account;
}

class _InvitationHub extends AccountHub {
  _InvitationHub(StoredAccount account)
    : _session = _Session(account),
      super(protocols: []);

  final _Session _session;

  @override
  AccountSession? session(String id) =>
      id == _session.account.id ? _session : null;
}

class _Requests extends PendingRequestsViewModel {
  final response = Completer<AcceptInviteResult>();
  int calls = 0;

  @override
  Future<AcceptInviteResult?> acceptInvite(
    GroupInvitation invite, {
    required String nick,
  }) {
    calls++;
    return response.future;
  }
}

void main() {
  const account = StoredAccount(
    id: 'a',
    config: XmppConfig('a@example.org', '', null),
  );
  final invite = GroupInvitation(
    account,
    'room@example.org',
    'bob@example.org',
    DateTime(2026),
  );
  final other = GroupInvitation(
    account,
    'other@example.org',
    'eve@example.org',
    DateTime(2026),
  );

  Future<AppLocalizations> mount(
    WidgetTester tester,
    _Requests model,
    Stream<List<GroupInvitation>> invites,
  ) async {
    final hub = _InvitationHub(account);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeSessionsProvider.overrideWithValue([]),
          roomInvitationsProvider.overrideWith((_) => invites),
          pendingRequestsViewModelProvider.overrideWith(() => model),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routes: {'/chat': (_) => const Scaffold(body: Text('opened chat'))},
          home: const PendingRequestsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.element(find.byType(PendingRequestsPage)).l10n;
  }

  testWidgets('one failed source does not hide invitations and can retry', (
    tester,
  ) async {
    final hub = _InvitationHub(account);
    addTearDown(hub.dispose);
    var attempts = 0;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          activeSessionsProvider.overrideWithValue([]),
          accountHubProvider.overrideWithValue(hub),
          roomInvitationsProvider.overrideWith((_) => Stream.value([invite])),
          subscriptionRequestsProvider.overrideWith((_) {
            attempts++;
            return attempts == 1
                ? Stream.error(StateError('offline'))
                : Stream.value([]);
          }),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PendingRequestsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(PendingRequestsPage)).l10n;
    expect(find.text(invite.roomId), findsOneWidget);
    expect(
      find.widgetWithText(AccountInlineLabel, account.userId),
      findsOneWidget,
    );
    expect(find.text(l.roomInvitationSubtitle(invite.sender)), findsOneWidget);
    await tester.tap(find.text(l.retry));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text(l.retry), findsNothing);
    expect(find.text(invite.roomId), findsOneWidget);
  });

  testWidgets('a failed response unlocks only its own row after reordering', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);
    final model = _Requests();
    final stream = StreamController<List<GroupInvitation>>()
      ..add([invite, other]);
    addTearDown(stream.close);
    final l = await mount(tester, model, stream.stream);
    final accept = find.byTooltip(l.accept);
    await tester.tap(accept.first);
    await tester.pump();
    stream.add([other, invite]);
    await tester.pump();
    await tester.pump();
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, other.roomId),
        matching: accept,
      ),
      findsOneWidget,
    );
    expect(accept, findsOneWidget);
    model.response.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text(l.operationFailed), findsOneWidget);
    expect(accept, findsNWidgets(2));
    expect(model.calls, 1);
  });

  testWidgets('accept opens the chat even if the invitation disappears first', (
    tester,
  ) async {
    final model = _Requests();
    final stream = StreamController<List<GroupInvitation>>()..add([invite]);
    addTearDown(stream.close);
    final l = await mount(tester, model, stream.stream);
    await tester.tap(find.byTooltip(l.accept));
    await tester.pump();
    stream.add([]);
    await tester.pumpAndSettle();
    expect(find.text(l.noPendingRequests), findsOneWidget);
    model.response.complete(
      const AcceptInviteResult.joined('a\x1froom@example.org'),
    );
    await tester.pumpAndSettle();
    expect(find.text('opened chat'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
