// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/ui/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui/home/adaptive_window.dart';
import 'package:resonchat/ui/home/shell_chrome.dart';
import 'package:resonchat/ui/home/shell_overlay.dart';
import 'package:resonchat/ui/settings/migration_section.dart';
import 'package:resonchat/ui/settings/settings_page.dart';

class _Xmpp extends Fake implements XmppSession {
  @override
  final db = AppDatabase(NativeDatabase.memory());
}

void main() {
  testWidgets(
    'settings adapt in place and only show the selected section in the window',
    (tester) async {
      final prefs = PrefsDatabase(NativeDatabase.memory());
      installAppPrefs(prefs);
      addTearDown(prefs.close);
      final hub = AccountHub(protocols: []);
      installAccountHub(hub);
      addTearDown(hub.dispose);
      final nav = GlobalKey<NavigatorState>();
      final observer = ShellChrome();
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.physicalSize = const Size(1400, 920);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            navigatorKey: nav,
            navigatorObservers: [observer],
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => ShellOverlay(
              child: ShellFrame(
                chrome: observer,
                navigatorKey: nav,
                child: child!,
              ),
            ),
            initialRoute: '/chats',
            routes: {'/chats': (_) => const Scaffold(body: Text('home'))},
            onGenerateRoute: (settings) => settings.name != '/settings'
                ? null
                : AdaptiveWindowRoute<void>(
                    settings: settings,
                    builder: (_) => const SettingsPage(),
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.settings));
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(SettingsPage)).l10n;
      expect(observer.layout.value.windowOpen, isTrue);
      expect(tester.getSize(find.byType(SettingsPage)).width, 960);
      expect(find.text(l.themeColor), findsOneWidget);
      expect(find.text(l.aboutBody), findsNothing);
      await tester.tap(find.text(l.messages));
      await tester.pumpAndSettle();
      expect(find.text('1 GB'), findsOneWidget);
      await tester.ensureVisible(find.text(l.cacheLimit));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.cacheLimit));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '0');
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(find.text(l.cacheLimitInvalid), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '512');
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(find.text('512 MB'), findsOneWidget);
      expect(await prefs.cacheLimitMb(), 512);
      await tester.tap(find.text(l.migrationTitle));
      await tester.pumpAndSettle();
      final migration = tester.state(find.byType(MigrationSection));
      await tester.tap(find.text(l.connection));
      await tester.pumpAndSettle();
      expect(find.text(l.translation), findsOneWidget);
      expect(find.text(l.devLogMode), findsNothing);
      await tester.tap(find.text(l.developer));
      await tester.pumpAndSettle();
      expect(find.text(l.devLogMode), findsOneWidget);
      expect(find.text(l.translation), findsNothing);
      await tester.tap(find.text(l.about));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.text(l.aboutBody)).width, greaterThan(600));
      tester.view.physicalSize = const Size(390, 780);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(tester.state(find.byType(MigrationSection)), same(migration));
      expect(find.text(l.themeColor), findsOneWidget);
      expect(find.text(l.devLogMode), findsOneWidget);
      expect(find.text(l.aboutBody), findsOneWidget);
      expect(tester.getSize(find.text(l.aboutBody)).width, greaterThan(320));
      tester.view.physicalSize = const Size(600, 390);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text(l.themeColor), findsNothing);
      expect(find.text(l.aboutBody), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(observer.layout.value.windowOpen, isFalse);
      expect(find.text('home'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  testWidgets('peer translations only write to the selected XMPP account', (
    tester,
  ) async {
    final first = _Xmpp(), second = _Xmpp();
    addTearDown(first.db.close);
    addTearDown(second.db.close);
    await first.db.setPeertransAdminsOnly(false);
    await second.db.setPeertransAdminsOnly(false);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                PeerTranslationTile(first),
                PeerTranslationTile(second),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(await first.db.peertransAdminsOnly(), isFalse);
    expect(await second.db.peertransAdminsOnly(), isTrue);
  });
}
