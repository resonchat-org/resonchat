// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/accounts/manage_accounts_page.dart';
import 'package:resonchat/ui_features/settings/matrix/account_settings_page.dart';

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
    expect(find.byType(MatrixSettingsTile), findsNothing);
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

  testWidgets('Matrix account settings stay bound to the selected session', (
    tester,
  ) async {
    final session = _Hub().session('b')!;
    await tester.pumpWidget(_app(Scaffold(body: MatrixSettingsTile(session))));
    await tester.tap(find.byType(MatrixSettingsTile));
    await tester.pumpAndSettle();
    final page = find.byType(MatrixSettingsPage);
    expect(tester.widget<MatrixSettingsPage>(page).session, same(session));
    expect(
      find.text(AppLocalizations.of(tester.element(page)).matrixReconnect),
      findsOneWidget,
    );
  });

  testWidgets(
    'startup account management enters chats when an account is enabled',
    (tester) async {
      await tester.pumpWidget(_app(const ManageAccountsPage()));
      await tester.pumpAndSettle();
      expect(find.byType(MatrixSettingsTile), findsNothing);
      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();
      expect(find.text('chat shell'), findsOneWidget);
    },
  );
}
