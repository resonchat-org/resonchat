// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/settings/socks5_proxy_sheet.dart';

void main() {
  testWidgets('proxy address and port errors clear independently inline', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Text('page')),
      ),
    );
    final context = tester.element(find.text('page'));
    final l = context.l10n;
    showSocks5ProxySheet(context);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, ' ');
    await tester.enterText(fields.last, '65536');
    await tester.ensureVisible(find.text(l.save));
    await tester.tap(find.text(l.save));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(fields.first).decoration?.errorText,
      l.socks5ProxyInvalidHost,
    );
    expect(
      tester.widget<TextField>(fields.last).decoration?.errorText,
      l.socks5ProxyInvalidPort,
    );
    expect(find.byType(SnackBar), findsNothing);
    await tester.enterText(fields.first, 'localhost');
    await tester.pumpAndSettle();
    expect(find.text(l.socks5ProxyInvalidHost), findsNothing);
    expect(find.text(l.socks5ProxyInvalidPort), findsOneWidget);
  });
}
