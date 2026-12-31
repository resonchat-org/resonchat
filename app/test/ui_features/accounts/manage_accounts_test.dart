// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/accounts/manage_accounts_page.dart';
import 'package:resonchat/ui_features/accounts/matrix/account_profile_page.dart';

class _Session extends Fake implements MatrixSession {
  _Session(this.account);
  @override
  final StoredAccount account;
  @override
  ConnectionStatus get status => ConnectionStatus.connected;
  @override
  Stream<void> get roomChanges => const Stream.empty();
}

class _Hub extends Fake implements AccountHub {
  @override
  final accounts = [
    for (final id in ['a', 'b', 'c'])
      StoredAccount(
        id: id,
        config: MatrixConfig('@$id:example.org'),
        enabled: id != 'c',
      ),
  ];
  @override
  MatrixSession? session(String id) {
    final account = accounts.firstWhere((a) => a.id == id);
    return account.enabled ? _Session(account) : null;
  }

  @override
  bool get hasEnabledAccounts => accounts.any((a) => a.enabled);
  @override
  Future<void> setEnabled(String id, bool enabled) async {
    final i = accounts.indexWhere((a) => a.id == id);
    accounts[i] = accounts[i].copyWith(enabled: enabled);
  }
}

Widget _app(Widget page) => ProviderScope(
  overrides: [
    accountHubProvider.overrideWithValue(_Hub()),
    // Simulate a session closing between opening the list and selecting a row.
    accountSessionProvider.overrideWith((ref, id) => null),
  ],
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: page,
    routes: {'/chats': (_) => const Text('chat shell')},
  ),
);

void main() {
  testWidgets('Me only exposes global settings beside the account list', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const ManageAccountsPage.me()));
    await tester.pumpAndSettle();
    expect(find.byType(MatrixAccountProfilePage), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(3));
  });

  testWidgets('Me tab does not draw a back arrow', (tester) async {
    await tester.pumpWidget(_app(const Scaffold(body: Text('chats'))));
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            builder: (_) => const ManageAccountsPage.me(),
          ),
        );
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(ManageAccountsPage)),
    );
    expect(find.text(l10n.tabMe), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('account management still draws a back arrow', (tester) async {
    await tester.pumpWidget(_app(const Scaffold(body: Text('chats'))));
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(builder: (_) => const ManageAccountsPage()),
        );
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets(
    'a closed Matrix session still exposes its own read-only profile',
    (tester) async {
      await tester.pumpWidget(
        _app(const MatrixAccountProfilePage(accountId: 'b')),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(MatrixAccountProfilePage));
      await tester.scrollUntilVisible(
        find.text(context.l10n.matrixReconnect),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(context.l10n.matrixReconnect), findsOneWidget);
      expect(find.text('@b:example.org'), findsWidgets);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(find.text(context.l10n.matrixCreateGroup), findsNothing);
      expect(find.text(context.l10n.createPublicChannel), findsNothing);
    },
  );

  testWidgets(
    'startup account management enters chats when an account is enabled',
    (tester) async {
      await tester.pumpWidget(_app(const ManageAccountsPage()));
      await tester.pumpAndSettle();
      expect(find.byType(MatrixAccountProfilePage), findsNothing);
      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();
      expect(find.text('chat shell'), findsOneWidget);
    },
  );
}
