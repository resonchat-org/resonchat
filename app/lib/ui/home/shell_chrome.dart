// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whether the home shell (`/chats`) is still in the root stack.
// Landscape draws its rail outside that stack, so the flag has to live on
// the navigator, not inside the shell route.

import 'package:flutter/widgets.dart';

import 'package:resonchat/ui/home/adaptive_window.dart';
import 'package:resonchat/ui/home/column_mode.dart';
import 'package:resonchat/ui/home/column_mode_sync.dart';
import 'package:resonchat/ui/home/landscape_rail.dart';

/// Tracks if `/chats` is under the current route.
///
/// A page pushed on top does not clear it: the shell is still there, and the
/// landscape rail stays beside the new page.
class ShellChrome extends NavigatorObserver {
  final layout = ValueNotifier((shellVisible: false, windowOpen: false));
  final _windows = <Route<dynamic>>{};
  final _shells = <Route<dynamic>>{};
  bool _scheduled = false;

  void _change(Route<dynamic>? route, {required bool entering}) {
    if (route == null) return;
    final Set<Route<dynamic>> routes;
    if (route is AdaptiveWindowRoute) {
      routes = _windows;
    } else if (route.settings.name == '/chats') {
      routes = _shells;
    } else {
      return;
    }
    if (entering) {
      routes.add(route);
    } else {
      routes.remove(route);
    }
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      layout.value = (
        shellVisible: _shells.isNotEmpty,
        windowOpen: _windows.isNotEmpty,
      );
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _change(route, entering: true);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _change(route, entering: false);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _change(route, entering: false);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _change(oldRoute, entering: false);
    _change(newRoute, entering: true);
  }
}

/// Keep the rail outside the navigator but inside the window's modal barrier.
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
    builder: (context, layout, navigator) => ColumnModeSync(
      navigatorKey: navigatorKey,
      suspended: layout.windowOpen,
      child: layout.shellVisible && usesNavigationRail(context)
          ? LandscapeFrame(
              navigatorKey: navigatorKey,
              windowOpen: layout.windowOpen,
              child: navigator!,
            )
          : navigator!,
    ),
  );
}
