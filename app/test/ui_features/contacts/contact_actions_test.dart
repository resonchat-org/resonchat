// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui_features/contacts/contact_actions.dart';
import 'package:resonchat/ui_features/contacts/contacts_tiles.dart';

class _Matrix extends Fake implements MatrixSession {
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@me:test'),
  );
}

class _Xmpp extends Fake implements XmppSession {
  _Xmpp(String id)
    : account = StoredAccount(id: id, config: XmppConfig('$id@test', '', null));
  @override
  final StoredAccount account;
}

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);
  @override
  final sessions = <AccountSession>[_Matrix(), _Xmpp('one'), _Xmpp('two')];
}

void main() {
  for (final mobile in [false, true]) {
    testWidgets('one discovery entry for mixed accounts (mobile: $mobile)', (
      tester,
    ) async {
      installAccountHub(_Hub());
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
      final l = tester.element(find.byType(Scaffold).first).l10n;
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
