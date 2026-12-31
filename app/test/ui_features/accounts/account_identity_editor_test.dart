// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/ui_features/accounts/account_identity_editor.dart';

void main() {
  testWidgets(
    'refresh clean display names and keep edits scoped to their account',
    (tester) async {
      Future<void> show(String id, String name, {String? serverName}) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: AccountIdentityEditor(
                  account: StoredAccount(
                    id: id,
                    displayName: name,
                    config: XmppConfig('$id@example.org', '', null),
                  ),
                  serverName: serverName,
                  shareUri: 'xmpp:$id@example.org',
                  enabled: true,
                ),
              ),
            ),
          ),
        );
      }

      String value() =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      await show('a', 'Alice');
      await show('a', 'Local');
      expect(value(), 'Local');
      await show('a', 'Local', serverName: 'Remote');
      expect(value(), 'Remote');
      await tester.enterText(find.byType(TextField), 'Unsaved');
      await show('a', 'Local', serverName: 'Refreshed');
      expect(value(), 'Unsaved');
      await show('b', 'Bob');
      expect(value(), 'Bob');
    },
  );
}
