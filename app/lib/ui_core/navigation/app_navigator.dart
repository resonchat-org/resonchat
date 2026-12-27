// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chats/search.dart';
import 'package:resonchat/ui_features/contacts/contacts_page.dart';
import 'package:resonchat/ui_features/login/login_page.dart';
import 'package:resonchat/ui_features/pending/pending_requests_page.dart';
import 'package:resonchat/ui_features/qr/qr_scan_page.dart';
import 'package:resonchat/ui_features/settings/automation_page.dart';
import 'package:resonchat/ui_features/settings/settings_page.dart';

export 'package:resonchat/state/chat_selection.dart';

class AppNavigator {
  const AppNavigator(this.navigator);
  factory AppNavigator.of(BuildContext context) =>
      AppNavigator(Navigator.of(context));

  final NavigatorState navigator;

  DesktopWindowsState? get _windows =>
      DesktopWindows.maybeOf(navigator.context);
  ProviderContainer get _container =>
      ProviderScope.containerOf(navigator.context, listen: false);

  static bool isHomeRoute(Route<dynamic> route) =>
      route.settings.name == '/chats' || route.isFirst;

  void openConversation(OpenChatArgs args) {
    final context = navigator.context;
    if (AppLayout.of(context) != AppLayout.desktop) {
      navigator.pushNamed('/chat', arguments: args);
      return;
    }
    final windows = _windows;
    final workspace = windows?.workspaceNavigator ?? navigator;
    _selectChat(args);
    windows?.revealWorkspace(navigator);
    if (workspace.canPop()) workspace.popUntil(isHomeRoute);
  }

  void _selectChat(OpenChatArgs args) {
    final container = _container;
    container.read(selectedChatArgsProvider.notifier).state = args;
    container.read(homeTabIndexProvider.notifier).state = 0;
  }

  Future<T?> openTaskForResult<T>(
    DesktopTask task,
    WidgetBuilder builder, {
    RouteSettings? settings,
  }) =>
      _windows?.showTaskForResult<T>(task, builder) ??
      navigator.push<T>(AppPageRoute<T>(builder: builder, settings: settings));

  Future<void> addAccount() => _openTask(
    DesktopTask.addAccount,
    (_) => const LoginPage(addAccountMode: true),
  );

  Future<void> searchContacts({String? accountId}) => _openTask(
    DesktopTask.contactSearch,
    (_) => ContactsPage.search(accountId: accountId),
  );

  Future<SearchHit?> openSearch({
    String? accountId,
    String? chatJid,
    String initial = '',
    bool calendar = false,
  }) => openTaskForResult<SearchHit>(
    DesktopTask.search,
    (_) => SearchPage(
      accountId: accountId,
      chatJid: chatJid,
      initial: initial,
      calendar: calendar,
    ),
  );

  Future<void> openPendingRequests() =>
      _openTask(DesktopTask.pending, (_) => const PendingRequestsPage());

  Future<String?> scanQr() =>
      openTaskForResult<String>(DesktopTask.scan, (_) => const QrScanPage());

  Future<void> openAutomation({bool review = false}) {
    final windows = _windows;
    if (review && windows != null) AutomationPage.reviewScheduled(windows);
    return _openTask(
      DesktopTask.automation,
      (_) => AutomationPage(review: review),
      settings: const RouteSettings(name: '/automation'),
    );
  }

  Future<void> _openTask(
    DesktopTask task,
    WidgetBuilder builder, {
    RouteSettings? settings,
  }) =>
      _windows?.showTask(task, builder) ??
      navigator.push(AppPageRoute<void>(builder: builder, settings: settings));

  Future<void> openSettings() =>
      _windows?.showTask(DesktopTask.settings, (_) => const SettingsPage()) ??
      navigator.pushNamed<void>('/settings');
}
