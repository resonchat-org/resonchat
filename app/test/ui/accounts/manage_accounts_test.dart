// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/accounts/manage_accounts_page.dart';
import 'package:resonchat/ui/settings/matrix/account_settings_page.dart';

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
  testWidgets('Me links each active Matrix account to its own settings', (
    tester,
  ) async {
    await tester.pumpWidget(_app(const ManageAccountsPage.me()));
    await tester.pumpAndSettle();
    final tiles = find.byType(MatrixSettingsTile);
    expect(tiles, findsNWidgets(2));
    await tester.tap(tiles.last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MatrixSettingsPage>(find.byType(MatrixSettingsPage))
          .session
          .account
          .id,
      'b',
    );
    expect(
      find.text(
        AppLocalizations.of(tester.element(find.byType(MatrixSettingsPage)))
            .matrixReconnect,
      ),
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
