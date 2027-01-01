// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';

class _Matrix extends Fake implements MatrixSession {
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@me:test'),
  );
}

void main() {
  testWidgets('quote blocks carry no extra blank lines', (tester) async {
    Future<double> height(String text) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                child: LinkifiedText(
                  text: text,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tester.getSize(find.byType(LinkifiedText)).height;
    }

    final quoteOnly = await height('> quoted');
    expect(await height('> quoted\n\nanswer'), greaterThan(quoteOnly));
    expect(
      await height('> quoted\n\nanswer'),
      await height('> quoted\nanswer'),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: LinkifiedText(
                text: '> quoted\n\nanswer',
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final answer = tester.getRect(find.text('answer', findRichText: true));
    final quote = tester.getRect(find.byType(QuoteRail));
    expect(answer.top - quote.bottom, lessThan(20));
  });

  for (final url in [
    'matrix:r/news:example.org',
    'https://matrix.to/#/%23news:example.org',
  ]) {
    testWidgets('tap $url to confirm in-app', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeSessionsProvider.overrideWithValue([_Matrix()]),
            accountMarkersProvider.overrideWithValue(const {}),
            accountSessionProvider.overrideWith((ref, id) => _Matrix()),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: LinkifiedText(text: url, style: const TextStyle()),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(LinkifiedText));
      await tester.pumpAndSettle();
      expect(find.text('#news:example.org'), findsOneWidget);
      expect(find.text('@me:test'), findsOneWidget);
      // The session was replaced while the confirmation was open.
      final l = tester.element(find.byType(LinkifiedText)).l10n;
      await tester.tap(find.text('@me:test'));
      await tester.pumpAndSettle();
      expect(find.text(l.noAccountReady), findsOneWidget);
    });
  }
}
