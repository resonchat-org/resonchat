// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/routes.dart';
import 'package:resonchat/ui_core/overlays/anchored_panel.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/accounts/account_qr_code.dart';
import 'package:resonchat/ui_features/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui_features/home/desktop_shell.dart';
import 'package:resonchat/ui_features/home/mobile_shell.dart';
import 'package:resonchat/ui_features/home/shell_chrome.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/settings/settings_page.dart';

class _Matrix extends Fake implements MatrixSession {}

class _OfflineHub extends AccountHub {
  _OfflineHub() : super(protocols: []);

  String? enabledId;
  @override
  Future<void> setEnabled(String id, bool enabled) async {
    enabledId = enabled ? id : null;
  }

  @override
  List<StoredAccount> get accounts => const [
    StoredAccount(
      id: 'a',
      config: XmppConfig('alice@example.org', '', null),
      displayName: 'Alice',
    ),
    StoredAccount(
      id: 'b',
      config: MatrixConfig('@bob:example.org'),
      displayName: 'Bob',
      enabled: false,
    ),
  ];
}

void main() {
  const chat = OpenChatArgs(
    'alice',
    threadId: 'topic',
    lockThread: true,
    focusMessageAnchor: 'm1',
  );
  late GlobalKey<NavigatorState> key;
  late ProviderContainer providers;

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(520, 840),
    bool blogs = false,
    bool spaces = false,
    ThemeData? theme,
    Widget workspace = const Scaffold(body: Text('workspace')),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    // A mobile test can resize into a shell that watches invitation policy.
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    providers = ProviderContainer(
      overrides: [
        hasXmppProvider.overrideWithValue(blogs),
        spaceSessionsProvider.overrideWithValue([if (spaces) _Matrix()]),
      ],
    );
    addTearDown(providers.dispose);
    final chrome = ShellChrome();
    key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: providers,
        child: MaterialApp(
          navigatorKey: key,
          theme: theme,
          navigatorObservers: [chrome],
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) => ShellOverlay(
            child: ShellFrame(chrome: chrome, navigatorKey: key, child: child!),
          ),
          initialRoute: '/chats',
          routes: {
            '/chats': (_) => workspace,
            '/chat': (_) => const MobileColumns(
              list: Scaffold(body: Text('list')),
              detail: Scaffold(body: TextField(key: ValueKey('draft'))),
            ),
            '/contacts': (_) => const Scaffold(body: Text('contact page')),
            '/spaces': (_) => const Scaffold(body: Text('spaces page')),
            '/blogs': (_) => const Scaffold(body: Text('blogs page')),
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

  Future<void> mountDesktop(
    WidgetTester tester, {
    AccountHub? accounts,
    Size size = const Size(1100, 840),
    bool blogs = false,
    bool spaces = false,
    ThemeData? theme,
  }) async {
    final hub = accounts ?? AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    await mount(tester, size: size, blogs: blogs, spaces: spaces, theme: theme);
  }

  testWidgets(
    'disabled Matrix account uses the same Account and Actions sections as XMPP',
    (tester) async {
      final hub = _OfflineHub();
      await mountDesktop(tester, accounts: hub);
      final l = key.currentContext!.l10n;
      await tester.tap(find.byTooltip(l.accounts));
      await tester.pumpAndSettle();
      expect(find.textContaining(l.accountDisabled), findsOneWidget);
      await tester.tap(find.text('Bob'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountQrCode), findsOneWidget);
      expect(find.text(l.accountDisabled), findsOneWidget);
      await tester.tap(find.text(l.actions));
      await tester.pumpAndSettle();
      expect(find.text(l.removeAccount), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(hub.enabledId, 'b');
      expect(find.byType(Dialog), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'rail hints inherit the tooltip theme and the menu points at its icon',
    (tester) async {
      await mountDesktop(tester, accounts: _OfflineHub());
      final l = key.currentContext!.l10n;
      final hint = tester.widget<Tooltip>(
        find.byWidgetPredicate((w) => w is Tooltip && w.message == l.contacts),
      );
      expect(hint.decoration, isNull);
      expect(hint.positionDelegate, isNotNull);

      final avatar = find.byTooltip(l.accounts);
      await tester.tap(avatar);
      await tester.pumpAndSettle();
      final menu = find.byWidgetPredicate(
        (w) => w is Material && w.shape is RailBubbleBorder,
      );
      expect(tester.getTopLeft(menu).dx, tester.getTopRight(avatar).dx + 5);
      final y = tester.getCenter(avatar).dy - tester.getTopLeft(menu).dy;
      final outline = tester
          .widget<Material>(menu)
          .shape!
          .getOuterPath(Offset.zero & tester.getSize(menu));
      expect(outline.contains(Offset(4, y)), isTrue);
      expect(outline.contains(Offset(4, y + 14)), isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('account menu animates from the rail and dismisses cleanly', (
    tester,
  ) async {
    await mountDesktop(tester, accounts: _OfflineHub());
    final avatar = find.byTooltip(key.currentContext!.l10n.accounts);
    final reveal = find.byType(PanelMenuReveal);
    await tester.tap(avatar);
    await tester.pump();
    final panel = tester.widget<PanelMenuReveal>(reveal);
    expect(panel.desktop, isTrue);
    expect(panel.alignment, Alignment.topLeft);
    expect(panel.animation.status, AnimationStatus.forward);
    await tester.pumpAndSettle();
    expect(panel.animation.status, AnimationStatus.completed);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(panel.animation.status, AnimationStatus.reverse);
    await tester.pumpAndSettle();
    expect(reveal, findsNothing);

    await tester.tap(avatar);
    await tester.pump();
    await tester.tap(avatar);
    await tester.pumpAndSettle();
    expect(reveal, findsNothing);
    await tester.tap(avatar);
    await tester.pumpAndSettle();
    expect(reveal, findsOneWidget);
    await tester.tapAt(const Offset(800, 500));
    await tester.pumpAndSettle();
    expect(reveal, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('keyboard selection closes the menu before opening a task', (
    tester,
  ) async {
    await mountDesktop(tester, accounts: _OfflineHub());
    final l = key.currentContext!.l10n;
    final avatar = find.byTooltip(l.accounts);
    final reveal = find.byType(PanelMenuReveal);
    final page = find.byType(AccountProfilePage);
    bool focused(String label) => tester
        .widget<TextButton>(find.widgetWithText(TextButton, label))
        .focusNode!
        .hasPrimaryFocus;

    await tester.tap(avatar);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(focused(l.addAccount), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(reveal, findsNothing);

    await tester.tap(avatar);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focused('Alice'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(page, findsNothing);
    expect(
      tester.widget<PanelMenuReveal>(reveal).animation.status,
      AnimationStatus.reverse,
    );
    await tester.pumpAndSettle();
    expect(reveal, findsNothing);
    expect(tester.widget<AccountProfilePage>(page).accountId, 'a');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('account hover fills the menu and releases on exit', (
    tester,
  ) async {
    await mountDesktop(tester, accounts: _OfflineHub());
    await tester.tap(find.byTooltip(key.currentContext!.l10n.accounts));
    await tester.pumpAndSettle();
    final menu = find.byWidgetPredicate(
      (w) => w is Material && w.shape is RailBubbleBorder,
    );
    final buttons = find.descendant(
      of: menu,
      matching: find.byType(TextButton),
    );
    expect(tester.getTopLeft(buttons.first), tester.getTopLeft(menu));
    expect(tester.getBottomRight(buttons.last), tester.getBottomRight(menu));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(buttons.first));
    await tester.pumpAndSettle();
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextButton>(buttons.first).focusNode!.hasFocus,
      isFalse,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('avatar menu opens account details and login in separate tasks', (
    tester,
  ) async {
    await mountDesktop(tester, accounts: _OfflineHub());
    final l = key.currentContext!.l10n;
    final page = find.byType(AccountProfilePage);
    await tester.tap(find.byTooltip(l.accounts));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(
      tester.getSize(find.widgetWithText(MenuItemButton, l.addAccount)).width,
      greaterThanOrEqualTo(260),
    );
    await tester.tap(find.text(l.addAccount));
    await tester.pumpAndSettle();
    expect(
      tester.widget<LoginPage>(find.byType(LoginPage)).addAccountMode,
      isTrue,
    );
    expect(find.text(l.addAccount), findsOneWidget);
    await tester.tap(find.byTooltip(l.close));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.byTooltip(l.accounts));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(tester.widget<AccountProfilePage>(page).accountId, 'a');
    expect(find.text(l.editProfile), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    expect(key.currentState!.canPop(), isFalse);
    await tester.tap(find.byTooltip(l.close));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.byType(Dialog), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'desktop account categories preserve edits and share a compact sidebar',
    (tester) async {
      await mountDesktop(tester, accounts: _OfflineHub());
      tester.view.physicalSize = const Size(1120, 760);
      await tester.pumpAndSettle();
      final l = key.currentContext!.l10n;
      await tester.tap(find.byTooltip(l.accounts));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      final layout = find.byType(SectionLayout);
      final sidebar = find
          .descendant(of: layout, matching: find.byType(ListView))
          .first;
      Finder category(String name) =>
          find.descendant(of: sidebar, matching: find.text(name));
      final nameField = find
          .descendant(of: layout, matching: find.byType(TextField))
          .first;
      expect(
        tester.getRect(sidebar).right,
        lessThan(tester.getRect(nameField).left),
      );
      expect(
        tester.getSize(find.widgetWithText(ListTile, l.actions)).height,
        lessThanOrEqualTo(48),
      );
      expect(
        tester.getCenter(find.byType(AccountQrCode)).dx,
        closeTo(tester.getCenter(nameField).dx, 0.5),
      );
      await tester.enterText(nameField, 'unsaved name');
      await tester.tap(category(l.actions));
      await tester.pumpAndSettle();
      expect(find.text(l.changePassword), findsOneWidget);
      expect(find.text(l.removeAccount), findsOneWidget);
      expect(find.text(l.enableAccount), findsOneWidget);
      expect(find.text('unsaved name'), findsNothing);
      await tester.tap(category(l.devices));
      await tester.pumpAndSettle();
      expect(find.text(l.otherOwnDevicesIntro), findsOneWidget);
      await tester.tap(category(l.account));
      await tester.pumpAndSettle();
      expect(find.text('unsaved name'), findsOneWidget);
      expect(key.currentState!.canPop(), isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'profile result returns to its caller on desktop and mobile',
    (tester) async {
      await mountDesktop(tester);
      final desktop = find.byType(DesktopWindows).evaluate().isNotEmpty;
      final nav = key.currentState!;
      final result = AppNavigator(nav).openTaskForResult<bool>(
        DesktopTask.roomProfile,
        (context) => Scaffold(
          body: TextButton(
            onPressed: () => DesktopWindows.finish(context, true),
            child: const Text('leave room'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(nav.canPop(), !desktop);
      expect(find.byType(Dialog), desktop ? findsOneWidget : findsNothing);
      if (!desktop) {
        final route = ModalRoute.of(tester.element(find.text('leave room')));
        expect(route, isA<AppPageRoute<bool>>());
      }
      await tester.tap(find.text('leave room'));
      await tester.pumpAndSettle();
      expect(await result, true);
      expect(nav.canPop(), isFalse);
      expect(find.text('workspace'), findsOneWidget);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );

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

  final railIndicator = find.descendant(
    of: find.byType(AnimatedSlide),
    matching: find.byType(DecoratedBox),
  );

  testWidgets('desktop cutouts stay on the rail edge without gutters', (
    tester,
  ) async {
    await mountDesktop(tester);
    final panel = find
        .ancestor(
          of: find.text('workspace'),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.borderRadius != null,
          ),
        )
        .first;
    final material = tester.widget<Material>(panel);
    const radius = Radius.circular(AppDimens.cardRadius);
    expect(material.clipBehavior, Clip.antiAlias);
    expect(material.borderRadius, const BorderRadius.horizontal(left: radius));
    final shell = tester.getRect(find.byType(DesktopShell));
    final bounds = tester.getRect(panel);
    expect(bounds.top, shell.top);
    expect(bounds.bottom, shell.bottom);
    expect(bounds.right, shell.right);
    expect(bounds.left, shell.left + 64);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'desktop rail slides to the latest selection without delaying tabs',
    (tester) async {
      await mountDesktop(tester, blogs: true);
      final chats = find.byIcon(Icons.chat_bubble_outline);
      final contacts = find.byIcon(Icons.people_outline);
      final blogs = find.byIcon(Icons.rss_feed_outlined);
      expect(tester.getCenter(railIndicator), tester.getCenter(chats));

      await tester.tap(blogs);
      await tester.pump();
      expect(providers.read(desktopTabProvider), 2);
      expect(tester.getSemantics(blogs), isSemantics(isSelected: true));
      expect(tester.getCenter(railIndicator), isNot(tester.getCenter(blogs)));

      await tester.pump(kMotionBase ~/ 4);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(providers.read(desktopTabProvider), 1);
      expect(tester.getCenter(railIndicator), tester.getCenter(contacts));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'desktop rail jumps to the visible Spaces slot with reduced motion',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await mountDesktop(
        tester,
        size: const Size(520, 480),
        spaces: true,
        theme: AppThemeTokens.dark(),
      );
      final spaces = find.byIcon(Icons.hub_outlined);
      await tester.tap(spaces);
      await tester.pump();
      expect(providers.read(desktopTabProvider), 3);
      expect(tester.getCenter(railIndicator), tester.getCenter(spaces));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('desktop hides blogs and falls back to chats without XMPP', (
    tester,
  ) async {
    await mountDesktop(tester);
    expect(find.byIcon(Icons.rss_feed_outlined), findsNothing);
    providers.read(homeTabIndexProvider.notifier).state = 2;
    await tester.pumpAndSettle();
    expect(providers.read(desktopTabProvider), 0);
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
    tester.view.physicalSize = const Size(600, 720);
    await tester.pumpAndSettle();
    expect(find.byType(MobileShell), findsNothing);
    expect(tester.state(find.byType(SettingsPage)), same(settings));
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pumpAndSettle();
    actions.openSettings();
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(SettingsPage)), same(settings));
    await tester.tap(find.text(l.settingsMessages));
    await tester.pumpAndSettle();
    expect(find.text(l.sendWithEnter), findsOneWidget);
    await tester.ensureVisible(find.text(l.archivedConversations));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.archivedConversations));
    await tester.pumpAndSettle();
    expect(find.text(l.noArchivedConversations), findsOneWidget);
    expect(tester.state(find.byType(SettingsPage)), same(settings));
    expect(key.currentState!.canPop(), isFalse);
    await tester.tap(find.byTooltip(l.close).last);
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(SettingsPage)), same(settings));
    await tester.ensureVisible(find.text(l.automatedSending));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.automatedSending));
    await tester.pumpAndSettle();
    expect(find.byType(TabBar), findsOneWidget);
    expect(tester.state(find.byType(SettingsPage)), same(settings));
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
    expect(find.byTooltip(l.close), findsNothing);
    await tester.tap(find.text(l.addAccount));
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

  testWidgets('the account drawer covers the app bar and mobile navigation', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 24);
    final selections = <String?>[];
    final hub = _OfflineHub();
    installAccountHub(hub);
    addTearDown(hub.dispose);
    await mount(
      tester,
      size: const Size(390, 840),
      workspace: Theme(
        data: AppThemeTokens.dark(),
        child: Scaffold(
          appBar: AppBar(title: const Text('Chats')),
          body: AccountFilterOverlay(
            accounts: hub.accounts,
            selectedAccountId: null,
            onSelected: selections.add,
            builder: (button) =>
                Align(alignment: Alignment.topLeft, child: button),
          ),
        ),
      ),
    );
    final l = key.currentContext!.l10n;
    final menu = find.byTooltip(l.accounts);
    final title = find.text(l.accounts);
    final drawer = find
        .ancestor(of: title, matching: find.byType(Material))
        .first;
    final contacts = find.byIcon(Icons.people);
    final dockTap = tester.getCenter(contacts);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(drawer), Offset.zero);
    expect(tester.getBottomLeft(drawer).dy, 840);
    final list = find.ancestor(of: title, matching: find.byType(ListView));
    expect(tester.getTopLeft(list).dy, 32);
    expect(tester.getBottomLeft(list).dy, 840 - 24);
    expect(contacts.hitTestable(), findsNothing);
    await tester.tapAt(dockTap);
    await tester.pumpAndSettle();
    expect(title, findsOneWidget);
    await tester.tapAt(const Offset(370, 54));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(contacts.hitTestable(), findsOneWidget);
    expect(selections, isEmpty);

    await tester.tap(menu);
    await tester.pumpAndSettle();
    key.currentState!.pushNamed('/settings');
    await tester.pumpAndSettle();
    expect(find.text('preferences').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(title, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(selections, isEmpty);

    tester.view.physicalSize = const Size(1080, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(drawer), Offset.zero);
    expect(tester.getBottomLeft(drawer).dy, 800);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(selections, ['a']);
  });

  testWidgets('spaces uses the same destination on the dock and rail', (
    tester,
  ) async {
    await mount(tester, size: const Size(320, 820), blogs: true, spaces: true);
    await tester.tap(find.byIcon(Icons.hub));
    await tester.pumpAndSettle();
    expect(find.text('spaces page'), findsOneWidget);
    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      3,
    );
    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();
    expect(find.text('accounts page'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.hub_outlined));
    await tester.pumpAndSettle();
    expect(find.text('spaces page'), findsOneWidget);
  }, variant: TargetPlatformVariant.mobile());

  testWidgets('without XMPP the last mobile tab still opens accounts', (
    tester,
  ) async {
    await mount(tester);
    expect(find.byIcon(Icons.rss_feed), findsNothing);
    await tester.tap(find.byIcon(Icons.person));
    await tester.pumpAndSettle();
    expect(find.text('accounts page'), findsOneWidget);
    tester.view.physicalSize = const Size(1080, 840);
    await tester.pumpAndSettle();
    expect(find.text('Blogs'), findsNothing);
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      2,
    );
  });

  testWidgets('mobile tabs are pages and back returns to the workspace', (
    tester,
  ) async {
    await mount(tester, blogs: true);
    await tester.tap(find.byIcon(Icons.rss_feed));
    await tester.pumpAndSettle();
    expect(find.text('blogs page'), findsOneWidget);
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
