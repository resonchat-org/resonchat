// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:animations/animations.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/net/socks5_config.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/delivery.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/text_scale.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/appearance/wallpaper_preferences.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/home/shell_chrome.dart';
import 'package:resonchat/ui_features/settings/auto_reply_rules.dart';
import 'package:resonchat/ui_features/settings/automation_page.dart';
import 'package:resonchat/ui_features/settings/migration_section.dart';
import 'package:resonchat/ui_features/settings/security_controls.dart';
import 'package:resonchat/ui_features/settings/setting_picker.dart';
import 'package:resonchat/ui_features/settings/settings_layout.dart';
import 'package:resonchat/ui_features/settings/settings_page.dart';
import 'package:resonchat/ui_features/settings/socks5_proxy_sheet.dart';
import 'package:resonchat/ui_features/settings/translation_settings_sheet.dart';
import 'package:resonchat/ui_features/settings/wallpaper_settings.dart';

class _Xmpp extends Fake implements XmppSession {
  @override
  final db = AccountDatabase(NativeDatabase.memory());
  @override
  final account = const StoredAccount(
    id: 'test',
    config: XmppConfig('a@example.org', '', null),
  );
  @override
  late final outbox = Outbox(XmppDelivery(this, db), db);
}

void main() {
  testWidgets(
    'the SOCKS5 switch names the action and reveals the endpoint fields',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final original = appNetwork.config;
      addTearDown(() => appNetwork.config = original);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('zh'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSocks5ProxySheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '启用 SOCKS5 代理');
      expect(toggle, findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(2));
      final l = tester.element(toggle).l10n;
      expect(find.text(l.enableSocks5ProxySummary), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '');
      await tester.enterText(find.byType(TextField).last, '0');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        await prefs.preferencesDao.socks5Proxy(),
        Socks5ProxyConfig.disabled,
      );
    },
  );

  testWidgets(
    'translation settings offer LibreTranslate without reusing the DeepL key',
    (tester) async {
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      const saved = TranslationPrefs(
        engine: TranslationEngineId.deepL,
        apiKey: 'test-key',
        deepLPro: false,
      );
      await globalDatabase.preferencesDao.saveTranslation(saved);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showTranslationSettingsSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final l = tester.element(find.text('open')).l10n;
      String key() => tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!
          .text;
      expect(key(), saved.apiKey);
      await tester.tap(find.text(l.translationEngine));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.translationLibreTranslate).last);
      await tester.pumpAndSettle();
      expect(find.text(l.translationBaseUrl), findsOneWidget);
      expect(key(), isEmpty);
      await tester.tap(find.text(l.translationEngine));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.translationDeepL).last);
      await tester.pumpAndSettle();
      expect(key(), saved.apiKey);
      await tester.enterText(find.byType(TextField).last, 'new-key');
      Navigator.of(tester.element(find.text(l.translationEngine))).pop();
      await tester.pumpAndSettle();
      expect(
        (await globalDatabase.preferencesDao.loadTranslation()).apiKey,
        saved.apiKey,
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'saved-key');
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(
        (await globalDatabase.preferencesDao.loadTranslation()).apiKey,
        'saved-key',
      );
    },
  );

  testWidgets(
    'OpenAI configuration validates and isolates protocol and URL drafts',
    (tester) async {
      final db = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(db);
      addTearDown(db.close);
      await db.preferencesDao.saveTranslation(
        const TranslationPrefs(
          engine: TranslationEngineId.openAiChatCompletions,
          apiKey: 'mock-key',
          model: 'mock-model',
          deepLPro: false,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showTranslationSettingsSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final l = tester.element(find.text('open')).l10n;
      Finder field(String label) => find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == label,
      );
      String value(String label) =>
          tester.widget<TextField>(field(label)).controller!.text;
      Future<void> select(String label) async {
        await tester.tap(find.text(l.translationEngine));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      String? keyHint() => tester
          .widget<TextField>(field(l.translationApiKey))
          .decoration!
          .helperText;

      expect(value(l.translationApiKey), 'mock-key');
      expect(keyHint(), l.translationApiKeyRequired);
      expect(keyHint(), isNot(contains(l.translationDeepL)));
      await tester.enterText(
        field(l.translationBaseUrl),
        'https://gateway.example/v1',
      );
      await tester.pumpAndSettle();
      expect(value(l.translationApiKey), isEmpty);
      expect(keyHint(), l.translationApiKeyOptional);
      await tester.enterText(field(l.translationBaseUrl), '');
      await tester.pumpAndSettle();
      expect(value(l.translationApiKey), 'mock-key');
      await select(l.translationOpenAiResponses);
      expect(value(l.translationApiKey), isEmpty);
      expect(value(l.translationOpenAiModel), isEmpty);
      await tester.ensureVisible(find.text(l.save));
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(find.text(l.translationOpenAiModelRequired), findsOneWidget);
      await select(l.translationOpenAiChatCompletions);
      expect(value(l.translationApiKey), 'mock-key');
      expect(value(l.translationOpenAiModel), 'mock-model');
      Navigator.of(tester.element(find.text(l.translationEngine))).pop();
      await tester.pumpAndSettle();
      expect(
        (await db.preferencesDao.loadTranslation()).engine,
        TranslationEngineId.openAiChatCompletions,
      );
    },
  );

  testWidgets('a failed screenshot query does not hide message rules', (
    tester,
  ) async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('org.resonchat.resonchat/privacy'),
      (call) async => throw PlatformException(code: 'unavailable'),
    );
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(children: [SecurityControls(), StrangerControls()]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(SecurityControls)).l10n;
    expect(find.text(l.strangerMessagesSummary), findsOneWidget);
    expect(find.text(l.reviewFirst), findsOneWidget);
    expect(find.text(l.preventScreenshots), findsNothing);
    await tester.tap(find.text(l.strangerInvites));
    await tester.pumpAndSettle();
    expect(await prefs.preferencesDao.strangerInvites(), isFalse);
  });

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
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      await prefs.preferencesDao.setString(prefTextScaleKey, '1.15');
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
      if (!AppLayout.resolve(platform, web: false, width: size.width).split) {
        expect(slider, findsNothing);
        await tester.tap(find.text(l.settingsAppearance));
        await tester.pumpAndSettle();
      }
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
        expect(
          await prefs.preferencesDao.getString(prefTextScaleKey),
          '${expected / 100}',
        );
      }
      await tester.ensureVisible(find.byTooltip(l.reset));
      await tester.tap(find.byTooltip(l.reset));
      await tester.pumpAndSettle();
      expect(scale(), 100);
      expect(find.text('${l.textSizeDefault} (100%)'), findsOneWidget);
      expect(await prefs.preferencesDao.getString(prefTextScaleKey), '1.0');
    }, variant: TargetPlatformVariant.only(platform));
  }

  Future<AppLocalizations> openSettings(
    WidgetTester tester, {
    required bool xmpp,
    required Size size,
    required Locale locale,
    bool reduceMotion = true,
    bool dark = true,
    bool asWindow = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [hasXmppProvider.overrideWithValue(xmpp)],
        child: MaterialApp(
          theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: locale,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
              disableAnimations: reduceMotion,
            ),
            child: asWindow
                ? ShellOverlay(child: DesktopWindows(child: child!))
                : child!,
          ),
          home: asWindow ? const SizedBox.shrink() : const SettingsPage(),
        ),
      ),
    );
    if (asWindow) {
      tester
          .state<DesktopWindowsState>(find.byType(DesktopWindows))
          .showTask(DesktopTask.settings, (_) => const SettingsPage());
    }
    await tester.pumpAndSettle();
    return tester.element(find.byType(SettingsPage)).l10n;
  }

  for (final (platform, size, dark, lang) in [
    (TargetPlatform.android, const Size(320, 640), false, 'en'),
    (TargetPlatform.android, const Size(840, 640), true, 'zh'),
    (TargetPlatform.linux, const Size(960, 680), true, 'zh'),
  ]) {
    testWidgets(
      'settings details align with Messages and chats at $size and 130%',
      (tester) async {
        final l = await openSettings(
          tester,
          xmpp: platform == TargetPlatform.linux,
          size: size,
          locale: Locale(lang),
          dark: dark,
          asWindow: platform == TargetPlatform.linux,
        );
        final layout = find.byType(SettingsLayout);
        final pages = tester.widget<SettingsLayout>(layout).categories;
        final split = AppLayout.of(tester.element(layout)).split;
        Future<void> open(String title) async {
          await tester.enterText(find.byType(TextField), title);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, title));
          await tester.pumpAndSettle();
        }

        final heading = find.descendant(
          of: find.byType(ExpressiveSectionLabel).first,
          matching: find.byType(Text),
        );
        final rows = find.descendant(
          of: find.byType(ExpressiveGroup),
          matching: find.byType(ListTile),
        );
        Rect part(ListTile tile, Widget child) => tester.getRect(
          find.descendant(
            of: find.byWidget(tile),
            matching: find.byWidget(child),
          ),
        );

        await open(l.settingsMessages);
        final label = tester.getRect(heading);
        final gap = tester.getRect(rows.first).top - label.bottom;
        final first = tester.widget<ListTile>(rows.first);
        final icon = part(first, first.leading!).left;
        final title = part(first, first.title!).left;
        final end = part(first, first.trailing!).right;
        for (final page in pages) {
          if (page.id == SettingsId.messages) continue;
          if (!split) {
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
          await open(page.title);
          final header = tester.getRect(heading);
          expect(header.topLeft, label.topLeft, reason: page.title);
          // Wrapped headings grow downwards; the gap below stays the same.
          final group = tester.widget<ExpressiveGroup>(
            find.byType(ExpressiveGroup).first,
          );
          final top = tester.getTopLeft(find.byWidget(group.children.first)).dy;
          expect(top - header.bottom, gap, reason: page.title);
          expect(rows, findsWidgets, reason: page.title);
          for (final tile in tester.widgetList<ListTile>(rows)) {
            expect(part(tile, tile.leading!).left, icon, reason: page.title);
            expect(part(tile, tile.title!).left, title, reason: page.title);
            if (tile.subtitle case final text?) {
              expect(part(tile, text).left, title, reason: page.title);
            }
            if (tile.trailing case final action?) {
              expect(part(tile, action).right, end, reason: page.title);
            }
          }
          if (page.id == SettingsId.appearance) {
            expect(tester.getRect(find.text('A').first).left, icon);
            expect(tester.getRect(find.text('A').last).right, end);
          }
          if (page.id == SettingsId.about) {
            final body = tester.getRect(find.text(l.aboutBody));
            expect(body.left, icon);
            expect(body.right, end);
          }
        }
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final (platform, size, dark, lang) in [
    (TargetPlatform.android, const Size(340, 640), false, 'en'),
    (TargetPlatform.linux, const Size(960, 600), true, 'zh'),
  ]) {
    testWidgets(
      'Appearance offers a plain background or a photo at 130% on $platform',
      (tester) async {
        final l = await openSettings(
          tester,
          xmpp: false,
          size: size,
          locale: Locale(lang),
          dark: dark,
          asWindow: platform == TargetPlatform.linux,
        );
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        if (platform == TargetPlatform.android) {
          await tap(find.text(l.settingsAppearance));
        }
        final entry = find.byType(WallpaperSetting);
        expect(entry, findsOneWidget);
        expect(find.text(l.wallpaperSummary), findsOneWidget);
        final container = ProviderScope.containerOf(
          tester.element(entry),
          listen: false,
        );
        await tap(entry);
        expect(find.text(lang == 'en' ? 'Bubble shape' : '气泡形状'), findsNothing);
        final preview = find.byType(WallpaperSurface);
        expect(preview, findsOneWidget);
        expect(
          tester.widget<WallpaperSurface>(preview).appearance.wallpaper,
          Wallpaper.none,
        );
        expect(find.text(l.wallpaperPhoto), findsOneWidget);
        expect(find.byType(ChoiceChip), findsNothing);
        expect(find.text(l.wallpaperBlur), findsNothing);
        final mobile = platform == TargetPlatform.android;
        if (!mobile) {
          expect(find.byType(MessageBubble), findsNWidgets(2));
          final canvas = tester.getRect(preview);
          expect(canvas.height, greaterThan(300));
          expect(
            tester.getTopLeft(find.text(l.wallpaperPhoto)).dx,
            greaterThan(canvas.right),
          );
          expect(find.text(l.wallpaperApply).hitTestable(), findsOneWidget);

          // Moving the preview must not move the settings window behind it.
          tester.view.physicalSize = const Size(1280, 880);
          await tester.pumpAndSettle();
          final settings = find.byType(SettingsPage);
          final parent = tester.getRect(settings);
          final windows = find.byType(Dialog);
          expect(windows, findsNWidgets(2));
          final settingsSize = tester.getSize(windows.first);
          final previewSize = tester.getSize(windows.last);
          expect(previewSize.width, lessThan(settingsSize.width));
          expect(previewSize.height, lessThan(settingsSize.height));
          final before = tester.getRect(preview);
          const delta = Offset(100, 60);
          await tester.drag(find.text(l.wallpaperPreview), delta);
          await tester.pumpAndSettle();
          expect(tester.getRect(preview), before.shift(delta));
          expect(tester.getRect(settings), parent);
          await tap(find.byTooltip(l.close).last);
          expect(preview, findsNothing);
          expect(entry.hitTestable(), findsOneWidget);
          expect(container.read(globalWallpaperProvider).requireValue, isNull);
          await tap(entry);
        }
        await tap(mobile ? find.byType(BackButton) : find.text(l.cancel));
        expect(container.read(globalWallpaperProvider).requireValue, isNull);
        await tap(entry);
        await tap(find.text(l.wallpaperApply));
        expect(preview, findsNothing);
        expect(entry.hitTestable(), findsOneWidget);
        expect(
          container.read(globalWallpaperProvider).requireValue!.wallpaper,
          Wallpaper.none,
        );
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'Android notification settings distinguish app access from a blocked channel',
    (tester) async {
      const channel = MethodChannel('org.resonchat.resonchat/keepalive');
      final opened = <bool>[];
      var enabled = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'notificationAccess') {
          return {'enabled': enabled, 'connectionEnabled': false};
        }
        expect(call.method, 'openNotificationSettings');
        opened.add(call.arguments['connection'] as bool);
        return true;
      });
      final l = await openSettings(
        tester,
        xmpp: false,
        size: const Size(340, 640),
        locale: const Locale('zh'),
      );
      await tester.enterText(find.byType(TextField), l.connectionNotification);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, l.connectionNotification));
      await tester.pumpAndSettle();
      expect(find.text(l.androidNotificationsBlocked), findsOneWidget);
      await tester.tap(find.text(l.systemNotifications));
      await tester.tap(find.text(l.connectionNotification));
      expect(opened, [false, false]);
      enabled = true;
      ProviderScope.containerOf(
        tester.element(find.byType(SettingsPage)),
        listen: false,
      ).invalidate(androidNotificationAccessProvider);
      await tester.pumpAndSettle();
      expect(find.text(l.androidNotificationsOn), findsOneWidget);
      expect(find.text(l.androidNotificationsOff), findsOneWidget);
      await tester.tap(find.text(l.connectionNotification));
      expect(opened.last, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'settings move the whole page on the shared axis, including search and back',
    (tester) async {
      final l = await openSettings(
        tester,
        xmpp: false,
        size: const Size(430, 850),
        locale: const Locale('zh'),
        reduceMotion: false,
      );
      Future<void> checkPage(
        String title,
        String content, {
        bool back = false,
      }) async {
        await tester.pump();
        final transitions = find.descendant(
          of: find.byType(SettingsPage),
          matching: find.byType(SharedAxisTransition),
        );
        expect(transitions, findsNWidgets(2));
        for (final page in tester.widgetList<SharedAxisTransition>(
          transitions,
        )) {
          expect(page.transitionType, SharedAxisTransitionType.horizontal);
          expect(page.child, isA<Scaffold>());
        }
        final top = tester.widget<SharedAxisTransition>(transitions.last);
        expect(
          top.animation.status,
          back ? AnimationStatus.reverse : AnimationStatus.forward,
        );
        expect(
          tester
              .widget<SharedAxisTransition>(transitions.first)
              .secondaryAnimation,
          same(top.animation),
        );
        await tester.pumpAndSettle();
        expect(find.text(title), findsWidgets);
        expect(find.text(content), findsWidgets);
      }

      await tester.tap(find.text(l.settingsPrivacy));
      await checkPage(l.settingsPrivacy, l.settingsSharing);
      expect(find.text(l.readReceipts), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await checkPage(l.settings, l.searchSettings, back: true);
      await tester.enterText(find.byType(TextField), l.readReceipts);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, l.readReceipts));
      await checkPage(l.settingsPrivacy, l.readReceipts);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, l.readReceipts));
      await tester.pump();
      await tester.pump(kPageTransitionDuration ~/ 3);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l.settingsProtection), findsNothing);
      expect(find.widgetWithText(ListTile, l.readReceipts), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'phone search opens an inline section and back restores the directory',
    (tester) async {
      final l = await openSettings(
        tester,
        xmpp: false,
        size: const Size(340, 640),
        locale: const Locale('zh'),
      );
      final search = find.byType(TextField);
      expect(find.text(l.searchSettings), findsOneWidget);
      expect(find.text(l.settingsAppearanceSummary), findsOneWidget);
      expect(find.byType(SwitchListTile), findsNothing);
      expect(find.text(l.themeColor), findsNothing);
      final viewLicenses = MaterialLocalizations.of(tester.element(search))
          .viewLicensesButtonLabel;
      await tester.enterText(search, viewLicenses);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, viewLicenses), findsOneWidget);
      for (final query in [
        l.deliveryReceipts,
        l.defaultEncryption,
        l.sendWithEnter,
      ]) {
        await tester.enterText(search, query);
        await tester.pumpAndSettle();
        expect(find.text(l.noSettingsFound), findsOneWidget);
      }
      await tester.enterText(search, l.readReceipts);
      await tester.pumpAndSettle();
      expect(
        find.text('${l.settingsPrivacy} › ${l.settingsSharing}'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(ListTile, l.readReceipts));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(SettingsPage),
          matching: find.byType(SharedAxisTransition),
        ),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(search, findsNothing);
      expect(
        find.widgetWithText(SwitchListTile, l.readReceipts),
        findsOneWidget,
      );
      expect(find.text(l.deliveryReceipts), findsNothing);
      expect(find.text(l.settingsProtection), findsOneWidget);
      expect(find.text(l.allowCalls), findsOneWidget);
      expect(find.byType(ExpressiveGroup), findsNWidgets(6));
      expect(find.byType(ExpressiveSectionLabel), findsNWidgets(6));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, l.readReceipts);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l.settingsAppearanceSummary), findsOneWidget);
      await tester.tap(find.text(l.settingsMessages));
      await tester.pumpAndSettle();
      expect(find.text(l.swipeAction), findsOneWidget);
      expect(find.text(l.translation), findsOneWidget);
      expect(find.text(l.messageThreads), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final (platform, width, dark) in [
    (TargetPlatform.linux, 760.0, false),
    (TargetPlatform.linux, 960.0, true),
    (TargetPlatform.android, 840.0, false),
  ]) {
    testWidgets(
      'settings selection uses inset menu rows only on desktop at $width',
      (tester) async {
        final l = await openSettings(
          tester,
          xmpp: true,
          size: Size(width, 680),
          locale: const Locale('zh'),
          dark: dark,
        );
        final directory = find.byKey(
          const PageStorageKey('settings-directory'),
        );
        final bounds = tester.getRect(directory);
        final appearance = find.widgetWithText(ListTile, l.settingsAppearance);
        final messages = find.widgetWithText(ListTile, l.settingsMessages);
        final first = tester.getRect(appearance);
        final next = tester.getRect(messages);
        if (platform == TargetPlatform.android) {
          expect(first.width, bounds.width);
          expect(next.top, first.bottom);
          return;
        }
        const menu = AppMenuMetrics.desktopMetrics;
        expect(first.left - bounds.left, 8);
        expect(bounds.right - first.right, 8);
        expect(first.height, kMinInteractiveDimension);
        expect(next.top - first.bottom, 4);
        void checkSelection(Finder row) {
          final tile = tester.widget<ListTile>(row);
          expect(tile.selected, isTrue);
          final ink = tester.widget<Ink>(
            find.descendant(of: row, matching: find.byType(Ink)),
          );
          final decoration = ink.decoration! as ShapeDecoration;
          final colors = Theme.of(tester.element(row)).colorScheme;
          expect(decoration.color, colors.secondaryContainer);
          expect(
            (decoration.shape as RoundedRectangleBorder).borderRadius,
            BorderRadius.circular(AppDimens.menuRadius),
          );
          final icon = tester.getRect(find.byWidget(tile.leading!));
          final title = tester.getRect(find.byWidget(tile.title!));
          expect(icon.left - bounds.left, menu.rowPadding.left);
          expect(icon.width, menu.iconSize);
          expect(title.left - icon.right, menu.iconGap);
        }

        checkSelection(appearance);
        await tester.tap(messages);
        await tester.pumpAndSettle();
        checkSelection(messages);
        expect(tester.widget<ListTile>(appearance).selected, isFalse);
        expect(tester.getRect(messages), next);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'desktop search observes account capabilities and preserves the category on resize',
    (tester) async {
      final l = await openSettings(
        tester,
        xmpp: true,
        size: const Size(960, 600),
        locale: const Locale('en'),
      );
      final search = find.byType(TextField);
      await tester.enterText(search, l.swipeAction);
      await tester.pumpAndSettle();
      expect(find.text(l.noSettingsFound), findsOneWidget);
      await tester.enterText(search, '  ${l.deliveryReceipts.toUpperCase()}  ');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, l.deliveryReceipts));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(SwitchListTile, l.deliveryReceipts),
        findsOneWidget,
      );
      expect(search, findsOneWidget);
      await tester.tap(find.byTooltip(l.clear));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, l.settingsPrivacy))
            .selected,
        isTrue,
      );
      await tester.enterText(search, l.appLockMethod);
      await tester.pumpAndSettle();
      final result = find.widgetWithText(ListTile, l.appLockMethod).first;
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(find.text(l.appLock).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      expect(search, findsOneWidget);
      expect(find.text(l.deliveryReceipts), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l.defaultEncryption), findsOneWidget);
      expect(find.text(l.settingsSharing), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(search, findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('auto reply editor stays usable with the keyboard open', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 560);
    addTearDown(tester.view.reset);
    final prefs = GlobalDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [globalDatabaseProvider.overrideWithValue(prefs)],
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
    expect(find.byType(ExpressiveCard), findsNothing);
    await tester.ensureVisible(find.text(l.autoReplyEnabled));
    await tester.tap(find.text(l.autoReplyEnabled));
    await tester.pumpAndSettle();
    expect(find.text(l.autoReplyEnabled), findsOneWidget);
    expect(find.text(l.autoReplyRuleCount(1)), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final desktop in [true, false]) {
    testWidgets(
      'history slider belongs only to the selected option',
      (tester) async {
        final l = await openSettings(
          tester,
          xmpp: true,
          size: Size(desktop ? 1100 : 350, 700),
          dark: desktop,
          locale: const Locale('zh'),
        );
        Future<void> tap(String text) async {
          final target = find.text(text).last;
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await tap(l.storageAndMedia);
        await tap(l.historySyncTitle);
        final title = find.text(l.historySyncTitle).last;
        final context = tester.element(title);
        final theme = Theme.of(context);
        final header = DefaultTextStyle.of(context).style;
        expect(header.fontSize, theme.textTheme.titleMedium!.fontSize);
        expect(header.fontWeight, FontWeight.w600);
        for (final label in [
          l.historySyncByCount,
          l.historySyncByDays,
          l.historySyncOff,
        ]) {
          await tap(label);
          final selected = find.widgetWithText(PickerOption, label);
          expect(tester.widget<PickerOption>(selected).selected, isTrue);
          if (label == l.historySyncOff) {
            expect(find.byType(SettingSlider<int>), findsNothing);
          } else {
            final slider = find.descendant(
              of: selected,
              matching: find.byType(SettingSlider<int>),
            );
            expect(slider, findsOneWidget);
            expect(
              tester
                  .element(slider)
                  .findAncestorWidgetOfExactType<ColoredBox>(),
              same(
                tester
                    .element(selected)
                    .findAncestorWidgetOfExactType<ColoredBox>(),
              ),
            );
          }
        }
        await tap(l.save);
        expect(find.byType(PickerOption), findsNothing);
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );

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
      final prefs = GlobalDatabase(NativeDatabase.memory());
      addTearDown(prefs.close);
      addTearDown(session.db.close);
      addTearDown(session.outbox.close);
      await session.db.outboxDao.replaceScheduled('b@example.org', null, [
        outgoingJob(
          'b@example.org',
          'id1',
          'private text',
        ).copyWith(scheduledAt: const Value(1)),
      ], allowCleared: false);
      await session.outbox.schedule.refresh();
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeSessionsProvider.overrideWithValue([session]),
            globalDatabaseProvider.overrideWithValue(prefs),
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
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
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
      const privacyChannel = MethodChannel('org.resonchat.resonchat/privacy');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        privacyChannel,
        (call) async => false,
      );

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
      expect(find.byType(ExpressiveGroup), findsOneWidget);
      expect(find.text(l.themeColorSummary), findsOneWidget);
      expect(find.text(l.languageSummary), findsOneWidget);
      expect(find.text(l.aboutBody), findsNothing);
      await tester.tap(find.text(l.settingsPrivacy));
      await tester.pumpAndSettle();
      expect(find.text(l.readReceipts), findsOneWidget);
      expect(find.text(l.appLock), findsOneWidget);
      expect(find.text(l.strangerMessages), findsOneWidget);
      await tester.tap(find.text(l.notifications));
      await tester.pumpAndSettle();
      expect(find.byType(ExpressiveGroup), findsOneWidget);
      expect(find.text(l.quietHours), findsOneWidget);
      await tester.tap(find.text(l.quietHours));
      await tester.pumpAndSettle();
      expect(find.text(l.quietHoursStartSummary), findsOneWidget);
      expect(find.text(l.quietHoursEndSummary), findsOneWidget);
      await tester.tap(find.text(l.storageAndMedia));
      await tester.pumpAndSettle();
      expect(find.text('1 GB'), findsOneWidget);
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
      await tester.tap(find.text(l.settingsMessages));
      await tester.pumpAndSettle();
      expect(find.text(l.cacheLimit), findsNothing);
      expect(find.text(l.translation), findsOneWidget);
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
      await tester.tap(find.text(l.storageAndMedia));
      await tester.pumpAndSettle();
      expect(find.text(l.storageSpaceSummary), findsNothing);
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
      expect(await prefs.preferencesDao.cacheLimitMb(), 512);
      await tester.tap(find.text(l.settingsDataManagement));
      await tester.pumpAndSettle();
      expect(find.text(l.storageSpaceSummary), findsOneWidget);
      expect(find.text(l.migrationExport), findsOneWidget);
      expect(find.text(l.migrationImport), findsOneWidget);
      expect(find.text(l.cacheLimit), findsNothing);
      final migration = tester.state(find.byType(MigrationSection));
      await tester.tap(find.text(l.settingsNetwork));
      await tester.pumpAndSettle();
      expect(find.text(l.socks5Proxy), findsOneWidget);
      expect(find.text(l.translation), findsNothing);
      expect(find.text(l.devLogMode), findsNothing);
      await tester.tap(find.text(l.settingsDeveloper));
      await tester.pumpAndSettle();
      expect(find.text(l.devLogMode), findsOneWidget);
      expect(find.text(l.translation), findsNothing);
      await tester.tap(find.text(l.about));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.text(l.aboutBody)).width, greaterThan(600));
      tester.view.physicalSize = const Size(390, 780);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(
        tester.state(find.byType(MigrationSection, skipOffstage: false)),
        same(migration),
      );
      expect(find.text(l.themeColor), findsNothing);
      expect(find.text(l.devLogMode), findsNothing);
      expect(find.text(l.aboutBody), findsOneWidget);
      expect(tester.getSize(find.text(l.aboutBody)).width, greaterThan(320));
      final licenses = MaterialLocalizations.of(
        tester.element(find.text(l.aboutBody)),
      );
      await tester.tap(find.text(licenses.viewLicensesButtonLabel));
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(l.aboutBody), findsOneWidget);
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
    await first.db.translationsDao.setPeertransAdminsOnly(false);
    await second.db.translationsDao.setPeertransAdminsOnly(false);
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
    expect(await first.db.translationsDao.peertransAdminsOnly(), isFalse);
    expect(await second.db.translationsDao.peertransAdminsOnly(), isTrue);
  });
}
