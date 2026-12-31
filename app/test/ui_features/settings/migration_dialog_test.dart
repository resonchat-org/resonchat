// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_features/settings/migration_dialog.dart';

void main() {
  const accounts = [
    StoredAccount(id: 'a', config: XmppConfig('alice@example.org', '', null)),
    StoredAccount(id: 'b', config: MatrixConfig('@bob:example.org')),
    StoredAccount(
      id: 'c',
      config: XmppConfig('carol@example.org', '', null),
      enabled: false,
    ),
  ];

  testWidgets(
    'starts with every account selected, requires one, and preserves list order',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SizedBox()),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      final result = migrationDialog(context, accounts, exporting: true);
      await tester.pumpAndSettle();
      final tiles = tester.widgetList<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(tiles.map((tile) => tile.value), [true, true, true, false, false]);
      final l = context.l10n;
      expect(
        find.widgetWithText(StatusLabel, l.accountDisabled),
        findsOneWidget,
      );
      expect(find.text('xmpp'), findsNWidgets(2));
      expect(find.text(l.migrationIdentityNote), findsOneWidget);
      expect(find.text(l.migrationAttachmentsSummary), findsOneWidget);
      final submit = find.byType(FilledButton);
      for (final i in [0, 1]) {
        final field = find.byType(TextField).at(i);
        await tester.ensureVisible(field);
        await tester.enterText(field, 'password for migration');
      }
      await tester.pump();
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      for (final id in ['a', 'b', 'c', 'c', 'a']) {
        final tile = find.byKey(ValueKey(id));
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
        if (id == 'c' && !tester.widget<CheckboxListTile>(tile).value!) {
          expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        }
      }
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      final options = (await result)!;
      expect(options.accounts.map((a) => a.id), ['a', 'c']);
      expect(options.identity, isFalse);
      expect(options.attachments, isFalse);
    },
  );
}
