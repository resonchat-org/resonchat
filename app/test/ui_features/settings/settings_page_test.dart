// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/shell_chrome.dart';
import 'package:resonchat/ui_core/layout/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/text_scale.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui_features/settings/auto_reply_rules.dart';
import 'package:resonchat/ui_features/settings/automation_page.dart';
import 'package:resonchat/ui_features/settings/migration_section.dart';
import 'package:resonchat/ui_features/settings/setting_picker.dart';
import 'package:resonchat/ui_features/settings/settings_page.dart';

class _Xmpp extends Fake implements XmppSession {
  @override
  final db = AppDatabase(NativeDatabase.memory());
  @override
  final account = const StoredAccount(
    id: 'test',
    config: XmppConfig('a@example.org', '', null),
  );
  @override
  late final outbox = Outbox(this, db);
}

void main() {
  for (final (platform, size) in [
    (TargetPlatform.android, const Size(340, 640)),
    (TargetPlatform.android, const Size(900, 640)),
    (TargetPlatform.linux, const Size(760, 560)),
  ]) {
    testWidgets('four text sizes apply live and persist at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final prefs = PrefsDatabase(NativeDatabase.memory());
      installAppPrefs(prefs);
      await prefs.setString(prefTextScaleKey, '1.15');
      addTearDown(prefs.close);
      final hub = AccountHub(protocols: []);
      installAccountHub(hub);
      addTearDown(hub.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (_, child) => AppTextScale(child: child!),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final slider = find.byType(Slider);
      final l = tester.element(find.byType(SettingsPage)).l10n;
      double scale() =>
          MediaQuery.textScalerOf(tester.element(find.text(l.themeMode)))
              .scale(100);
      expect(tester.widget<Slider>(slider).divisions, 3);
      expect(scale(), closeTo(115, 0.01));
      for (final direction in [1, -1]) {
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        await tester.drag(
          slider,
          Offset(direction * tester.getSize(slider).width, 0),
        );
        await tester.pumpAndSettle();
        final expected = direction == 1 ? 130 : 85;
        expect(scale(), closeTo(expected, 0.01));
        expect(find.textContaining('$expected%'), findsOneWidget);
        expect(await prefs.getString(prefTextScaleKey), '${expected / 100}');
      }
      await tester.ensureVisible(find.byTooltip(l.reset));
      await tester.tap(find.byTooltip(l.reset));
      await tester.pumpAndSettle();
      expect(scale(), 100);
      expect(await prefs.getString(prefTextScaleKey), '1.0');
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('auto reply editor stays usable with the keyboard open', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 560);
    addTearDown(tester.view.reset);
    final prefs = PrefsDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [prefsDatabaseProvider.overrideWithValue(prefs)],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AutoReplyRules(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(AutoReplyRules)).l10n;
    await tester.tap(find.byTooltip(l.autoReplyAdd));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'hello');
    await tester.enterText(find.byType(TextField).last, 'world');
    await tester.ensureVisible(find.text(l.save));
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(find.text(l.save)).dy, lessThan(300));
    await tester.tap(find.text(l.save));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('world'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final desktop in [true, false]) {
    testWidgets(
      'setting editor scrolls and saves only on confirmation',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 900 : 430, 280);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: Text('open')),
          ),
        );
        final context = tester.element(find.text('open'));
        final l = context.l10n;
        Future<int?> open() => editSetting<int>(
          context,
          title: l.previewMaxFileSize,
          current: 1,
          editor: (value, change) => Column(
            children: [
              SettingSlider<int>(
                options: const [1, 2, 3],
                label: (n) => '$n MB',
                value: value,
                onChanged: change,
              ),
              const SizedBox(height: 180),
            ],
          ),
        );
        for (final save in [false, true]) {
          final result = open();
          await tester.pumpAndSettle();
          expect(find.byType(desktop ? Dialog : BottomSheet), findsOneWidget);
          final slider = tester.widget<Slider>(find.byType(Slider));
          expect(slider.value, 0);
          slider.onChanged!(1);
          await tester.pumpAndSettle();
          expect(find.text('2 MB'), findsOneWidget);
          if (save) {
            await tester.ensureVisible(find.text(l.save));
            await tester.pumpAndSettle();
            await tester.tap(find.text(l.save));
          } else if (desktop) {
            await tester.tap(find.byTooltip(l.close));
          } else {
            Navigator.pop(context);
          }
          await tester.pumpAndSettle();
          expect(await result, save ? 2 : null);
        }
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }

  testWidgets(
    'review opens the scheduled tab and cancelling keeps the reminder',
    (tester) async {
      final session = _Xmpp();
      final prefs = PrefsDatabase(NativeDatabase.memory());
      addTearDown(prefs.close);
      addTearDown(session.db.close);
      addTearDown(session.outbox.close);
      await session.db.setMetaValue(
        'scheduled:b@example.org',
        '[{"id":"id1","text":"private text","at":1}]',
      );
      await session.outbox.schedule.refresh();
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeSessionsProvider.overrideWithValue([session]),
            prefsDatabaseProvider.overrideWithValue(prefs),
          ],
          child: MaterialApp(
            navigatorKey: nav,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (_, child) =>
                ScheduleReminder(navigatorKey: nav, child: child!),
            home: const Scaffold(body: Text('home')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l = tester.element(find.text('home')).l10n;
      expect(find.text('private text'), findsNothing);
      await tester.tap(find.text(l.viewAction));
      await tester.pumpAndSettle();
      expect(find.text('private text'), findsOneWidget);
      await tester.tap(find.text('private text'));
      await tester.pumpAndSettle();
      expect(find.text(l.scheduleOnce), findsOneWidget);
      await tester.tap(find.text(l.scheduleOnce));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.scheduleMonthly).last);
      await tester.pumpAndSettle();
      expect(find.textContaining(l.scheduleIndependent), findsOneWidget);
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.scheduleSendNow));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      expect(find.text('private text'), findsOneWidget);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text(l.scheduleReview(1)), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      // Drift releases the last watched query on the next timer turn.
      await tester.pump(Duration.zero);
    },
  );

  testWidgets(
    'mobile settings preserve section state on a full page across the 840 dp breakpoint',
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
                : MaterialPageRoute<void>(
                    settings: settings,
                    builder: (_) => const SettingsPage(),
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      final l = tester.element(find.byType(SettingsPage)).l10n;
      expect(observer.layout.value.page, '/settings');
      expect(find.byType(Dialog), findsNothing);
      expect(find.text(l.themeColor), findsOneWidget);
      expect(find.text(l.aboutBody), findsNothing);
      await tester.tap(find.text(l.privacy));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(l.mapTileServer));
      await tester.tap(find.text(l.mapTileServer));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'invalid');
      await tester.pumpAndSettle();
      expect(find.text(l.mapTileServerInvalid), findsOneWidget);
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.mapTileServer));
      await tester.pumpAndSettle();
      expect(find.text(l.mapTileServerInvalid), findsNothing);
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.messages));
      await tester.pumpAndSettle();
      expect(find.text('1 GB'), findsOneWidget);
      await tester.ensureVisible(find.text(l.automatedSending));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.automatedSending));
      await tester.pumpAndSettle();
      expect(find.text(l.autoReplyEnabled), findsOneWidget);
      await tester.tap(find.text(l.scheduledMessages));
      await tester.pumpAndSettle();
      expect(find.text(l.noScheduledMessages), findsOneWidget);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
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
      tester.view.physicalSize = const Size(840, 500);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text(l.themeColor), findsNothing);
      expect(find.text(l.aboutBody), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(observer.layout.value.page, '/chats');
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
