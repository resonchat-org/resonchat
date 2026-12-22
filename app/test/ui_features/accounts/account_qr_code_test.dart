// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/accounts/account_qr_code.dart';

void main() {
  testWidgets('paints the account QR', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: AccountQrCode(data: 'xmpp:user@example.com?omemo-sid-1=ab'),
        ),
      ),
    );
    expect(find.byType(AccountQrCode), findsOneWidget);
    expect(find.bySemanticsLabel('QR code'), findsOneWidget);
  });
}
