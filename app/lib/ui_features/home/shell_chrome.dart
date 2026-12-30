// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/mobile_tab_route.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/home/desktop_shell.dart';
import 'package:resonchat/ui_features/home/mobile_shell.dart';

/// Observe the actual root routes, including browser back and route replacement.
/// A popup blocks the chrome without changing the page beneath it.
class ShellChrome extends NavigatorObserver {
  final layout =
      ValueNotifier<({String? page, bool shellVisible, bool modalOpen})>((
        page: null,
        shellVisible: false,
        modalOpen: false,
      ));
  final _routes = <Route<dynamic>>[];
  bool _scheduled = false;

  void _publish() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final page = _routes.reversed.whereType<PageRoute<dynamic>>().firstOrNull;
      layout.value = (
        page: page?.settings.name,
        shellVisible: _routes.any((route) => route.settings.name == '/chats'),
        modalOpen: _routes.lastOrNull is PopupRoute,
      );
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    MobileTabRoute.switchTabs(previousRoute, route);
    _routes.add(route);
    _publish();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    MobileTabRoute.switchTabs(route, previousRoute, back: true);
    _routes.remove(route);
    _publish();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _publish();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute == null) return;
    final index = _routes.indexOf(oldRoute);
    if (index < 0) return;
    MobileTabRoute.switchTabs(oldRoute, newRoute);
    _routes.removeAt(index);
    if (newRoute != null) _routes.insert(index, newRoute);
    _publish();
  }
}

/// Keep desktop tasks outside the workspace navigator.
class ShellFrame extends StatelessWidget {
  const ShellFrame({
    super.key,
    required this.chrome,
    required this.navigatorKey,
    required this.child,
  });
  final ShellChrome chrome;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chrome.layout,
    child: child,
    builder: (context, layout, navigator) {
      if (AppLayout.isDesktop) {
        return DesktopWindows(
          workspaceKey: navigatorKey,
          workspaceModal: layout.modalOpen,
          child: layout.shellVisible
              ? DesktopShell(
                  navigatorKey: navigatorKey,
                  blocked: layout.modalOpen,
                  child: navigator!,
                )
              : navigator!,
        );
      }
      return MobileShell(
        navigatorKey: navigatorKey,
        page: layout.page,
        modalOpen: layout.modalOpen,
        child: navigator!,
      );
    },
  );
}
