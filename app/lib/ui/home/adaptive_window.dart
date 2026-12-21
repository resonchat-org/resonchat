// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:resonchat/ui/home/column_mode.dart';

/// Opt in at the named route. Keep the same route and page state across
/// resizes, including when a sheet or another page is open above the window.
class AdaptiveWindowRoute<T> extends PopupRoute<T> {
  AdaptiveWindowRoute({required super.settings, required this.builder});

  final WidgetBuilder builder;
  final _pageKey = GlobalKey();

  @override
  Color get barrierColor => Colors.black45;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel =>
      MaterialLocalizations.of(navigator!.context).modalBarrierDismissLabel;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final page = KeyedSubtree(
      key: _pageKey,
      child: Builder(builder: builder),
    );
    return Builder(
      builder: (context) {
        if (!isColumnMode(context)) return page;
        return SafeArea(
          child: Dialog(
            insetPadding: const EdgeInsets.all(16),
            clipBehavior: Clip.antiAlias,
            constraints: const BoxConstraints(maxWidth: 960, maxHeight: 720),
            child: ScaffoldMessenger(child: page),
          ),
        );
      },
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(opacity: animation, child: child);
}
