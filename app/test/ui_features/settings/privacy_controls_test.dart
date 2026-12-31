// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/settings/privacy_controls.dart';

void main() {
  for (final xmpp in [false, true]) {
    testWidgets('OS sharing requires app sharing (XMPP: $xmpp)', (
      tester,
    ) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      installAccountHub(AccountHub(protocols: []));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(xmpp ? 360 : 820, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: xmpp ? AppThemeTokens.dark() : AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale(xmpp ? 'zh' : 'en'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PrivacyControls(hasXmpp: xmpp, deviceInfo: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(PrivacyControls)).l10n;
      final app = find.widgetWithText(SwitchListTile, l.shareAppInfo);
      final os = find.widgetWithText(SwitchListTile, l.shareOsInfo);
      SwitchListTile tile(Finder f) => tester.widget<SwitchListTile>(f);
      expect(
        tester.getTopLeft(find.text(l.shareAppInfo)).dx,
        tester.getTopLeft(find.text(l.shareOsInfo)).dx,
      );
      expect(tile(app).value, isTrue);
      expect(tile(os).value, isFalse);
      await tester.ensureVisible(os);
      await tester.tap(os);
      await tester.pumpAndSettle();
      expect(tile(os).value, isTrue);
      await tester.tap(app);
      await tester.pumpAndSettle();
      expect(tile(os).onChanged, isNull);
      expect(tile(os).value, isFalse);
      await tester.tap(app);
      await tester.pumpAndSettle();
      expect(tile(os).value, isTrue);
    });
  }
}
