// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/desktop_shell.dart';
import 'package:resonchat/ui_core/layout/mobile_shell.dart';
import 'package:resonchat/ui_core/layout/shell_chrome.dart';
import 'package:resonchat/ui_core/layout/shell_overlay.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/routes.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/settings/settings_page.dart';

void main() {
  const chat = OpenChatArgs(
    'alice',
    threadId: 'topic',
    lockThread: true,
    focusMessageAnchor: 'm1',
  );
  late GlobalKey<NavigatorState> key;
  late ProviderContainer providers;

  Future<void> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(520, 840);
    addTearDown(tester.view.reset);
    providers = ProviderContainer();
    addTearDown(providers.dispose);
    final chrome = ShellChrome();
    key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: providers,
        child: MaterialApp(
          navigatorKey: key,
          navigatorObservers: [chrome],
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) => ShellOverlay(
            child: ShellFrame(chrome: chrome, navigatorKey: key, child: child!),
          ),
          initialRoute: '/chats',
          routes: {
            '/chats': (_) => const Scaffold(body: Text('workspace')),
            '/chat': (_) => const MobileColumns(
              list: Scaffold(body: Text('list')),
              detail: Scaffold(body: TextField(key: ValueKey('draft'))),
            ),
            '/contacts': (_) => const Scaffold(body: Text('contact page')),
            '/me': (_) => const Scaffold(body: Text('accounts page')),
          },
          onGenerateRoute: (route) => route.name == '/settings'
              ? MaterialPageRoute<void>(
                  settings: route,
                  builder: (_) => const Scaffold(body: Text('preferences')),
                )
              : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> mountDesktop(WidgetTester tester) async {
    final prefs = PrefsDatabase(NativeDatabase.memory());
    installAppPrefs(prefs);
    addTearDown(prefs.close);
    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    await mount(tester);
  }

  testWidgets('a search result dismisses the task and the underlying profile', (
    tester,
  ) async {
    await mountDesktop(tester);
    final nav = key.currentState!;
    final actions = AppNavigator(nav);
    actions.openConversation(chat);
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('profile')),
      ),
    );
    await tester.pumpAndSettle();
    final windows = tester.state<DesktopWindowsState>(
      find.byType(DesktopWindows),
    );
    final closed = windows.showTask(
      DesktopTask.search,
      (_) => const Text('hit'),
    );
    await tester.pumpAndSettle();
    const hit = OpenChatArgs('alice', focusMessageAnchor: 'm2');
    AppNavigator.of(tester.element(find.text('hit'))).openConversation(hit);
    await tester.pumpAndSettle();
    await closed;
    expect(find.text('profile'), findsNothing);
    expect(find.text('workspace'), findsOneWidget);
    expect(nav.canPop(), isFalse);
    expect(providers.read(selectedChatArgsProvider), same(hit));
    expect(providers.read(selectedChatArgsProvider)?.threadId, isNull);
    actions.openConversation(chat);
    await tester.pumpAndSettle();
    expect(providers.read(selectedChatArgsProvider), same(chat));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('desktop settings stay independent of the main navigator', (
    tester,
  ) async {
    await mountDesktop(tester);
    expect(find.byType(DesktopShell), findsOneWidget);
    expect(find.byType(DesktopWindows), findsOneWidget);
    expect(find.byType(MobileShell), findsNothing);
    final actions = AppNavigator(key.currentState!);
    providers.read(homeTabIndexProvider.notifier).state = 1;
    actions.openConversation(chat);
    await tester.pumpAndSettle();
    expect(providers.read(homeTabIndexProvider), 0);
    expect(providers.read(selectedChatArgsProvider), same(chat));
    expect(key.currentState!.canPop(), isFalse);
    actions.openSettings();
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(key.currentState!.canPop(), isFalse);
    final l = key.currentContext!.l10n;
    bool workspaceActive() =>
        TickerMode.valuesOf(tester.element(find.text('workspace'))).enabled;
    expect(workspaceActive(), isFalse);
    final settings = tester.state(find.byType(SettingsPage));
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pumpAndSettle();
    actions.openSettings();
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(SettingsPage)), same(settings));
    await tester.tap(find.text(l.messages));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(l.automatedSending));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.automatedSending));
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsOneWidget);
    expect(find.byType(SettingsPage), findsNothing);
    final done = actions.openAutomation(review: true);
    await tester.pumpAndSettle();
    expect(find.text(l.noScheduledMessages), findsOneWidget);
    await tester.tap(find.byTooltip(l.close).last);
    await tester.pumpAndSettle();
    await done;
    expect(tester.state(find.byType(SettingsPage)), same(settings));
    expect(find.text(l.automatedSending), findsOneWidget);
    await tester.tap(find.byTooltip(l.close));
    await tester.pumpAndSettle();
    expect(find.text('workspace'), findsOneWidget);
    expect(workspaceActive(), isTrue);
    expect(key.currentState!.canPop(), isFalse);
    await tester.tap(find.byTooltip(l.accounts));
    await tester.pumpAndSettle();
    expect(find.byTooltip(l.close), findsOneWidget);
    await tester.tapAt(const Offset(18, 300));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    await tester.tap(find.byTooltip(l.close));
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'mobile keeps the chat, draft and history under settings across 840 dp',
    (tester) async {
      await mount(tester);
      expect(find.byType(MobileShell), findsOneWidget);
      final actions = AppNavigator(key.currentState!);
      actions.openConversation(chat);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('draft'));
      final state = tester.state(field);
      final route = ModalRoute.of(tester.element(field))!;
      expect(find.text('list'), findsNothing);
      await tester.enterText(field, 'unsent');
      actions.openSettings();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(840, 860);
      await tester.pumpAndSettle();
      expect(find.text('preferences'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('list'), findsOneWidget);
      expect(tester.state(field), same(state));
      await showWithResize(tester, tester.element(field));
      for (final width in [839.0, 1040.0, 360.0]) {
        tester.view.physicalSize = Size(width, 860);
        await tester.pumpAndSettle();
        expect(tester.state(field), same(state));
        expect(find.text('unsent'), findsOneWidget);
        expect(ModalRoute.of(tester.element(field)), same(route));
        expect(route.settings.arguments, same(chat));
        expect(find.text('list'), width >= 840 ? findsOneWidget : findsNothing);
      }
      expect(providers.read(selectedChatArgsProvider), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('workspace'), findsOneWidget);
      expect(key.currentState!.canPop(), isFalse);
    },
    variant: TargetPlatformVariant.mobile(),
  );

  testWidgets('a missing account removes only the stale chat route', (
    tester,
  ) async {
    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    await mount(tester);
    final navigator = key.currentState!;
    navigator.push(
      buildAppRoute(
        const RouteSettings(name: '/chat', arguments: 'gone\x1fpeer'),
      )!,
    );
    navigator.pushNamed('/me');
    await tester.pumpAndSettle();
    expect(find.text('accounts page'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('workspace'), findsOneWidget);
    expect(navigator.canPop(), isFalse);
  });

  testWidgets('mobile tabs are pages and back returns to the workspace', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byIcon(Icons.people));
    await tester.pumpAndSettle();
    expect(find.text('contact page'), findsOneWidget);
    tester.view.physicalSize = const Size(1080, 840);
    await tester.pumpAndSettle();
    expect(find.text('contact page'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();
    expect(find.text('accounts page'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('workspace'), findsOneWidget);
  }, variant: TargetPlatformVariant.mobile());
}

Future<void> showWithResize(WidgetTester tester, BuildContext context) async {
  showDialog<void>(
    context: context,
    builder: (_) => const AlertDialog(title: Text('confirm')),
  );
  await tester.pumpAndSettle();
  tester.view.physicalSize = const Size(480, 820);
  await tester.pumpAndSettle();
  expect(find.text('confirm'), findsOneWidget);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}
