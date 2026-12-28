// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart' show RenderClipPath;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/mobile_tabs.dart';
import 'package:resonchat/ui_core/theme/motion.dart';

/// Both visible routes follow the same animation, even for pushReplacement,
/// which does not give the replaced route a secondary animation.
class MobileTabRoute extends AppPageRoute<void> {
  MobileTabRoute({required super.settings, required super.builder});

  static final paths = List<String>.unmodifiable(
    MobileTab.values.map((tab) => tab.path),
  );
  // The open conversation shares Chats' destination in the expanded rail.
  int get _index =>
      paths.indexOf(settings.name == '/chat' ? '/chats' : settings.name!);
  final _body = GlobalKey();
  GlobalKey? _destination;
  Animation<double>? _driver;
  bool _incoming = false;
  double _direction = 1;

  static void switchTabs(
    Route<dynamic>? from,
    Route<dynamic>? to, {
    bool back = false,
  }) {
    if (AppLayout.isDesktop ||
        from is! MobileTabRoute ||
        to is! MobileTabRoute) {
      return;
    }
    final oldIndex = from._index;
    final newIndex = to._index;
    if (oldIndex == newIndex) return;
    // Hero measurement can set the route animation to completed for one frame.
    final animation = (back ? from : to).controller!.view;
    if (!animation.status.isAnimating) return;
    final direction = newIndex > oldIndex ? 1.0 : -1.0;
    from._destination = to._body;
    from._start(animation, direction, incoming: false);
    to._start(animation, direction, incoming: true);
  }

  void _start(
    Animation<double> driver,
    double direction, {
    required bool incoming,
  }) {
    _driver?.removeStatusListener(_finish);
    _incoming = incoming;
    _direction = direction;
    _driver = driver..addStatusListener(_finish);
    changedInternalState();
  }

  void _finish(AnimationStatus status) {
    if (status.isAnimating) return;
    _driver?.removeStatusListener(_finish);
    _driver = null;
    _destination = null;
    changedInternalState();
  }

  @override
  void dispose() {
    _driver?.removeStatusListener(_finish);
    super.dispose();
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final driver = _driver;
    if (driver == null) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      return Offstage(offstage: !_incoming, child: child);
    }
    return LayoutBuilder(
      builder: (_, bounds) => AnimatedBuilder(
        animation: driver,
        child: child,
        builder: (context, page) {
          final progress = Curves.easeInOutCubic.transform(
            driver.status == AnimationStatus.reverse
                ? 1 - driver.value
                : driver.value,
          );
          final dx = (_incoming ? 1 - progress : -progress) * _direction;
          return IgnorePointer(
            child: ClipPath(
              clipper: _TabClip(_body, dx, _incoming ? null : _destination),
              child: _TabOffset(dx: dx * bounds.maxWidth, child: page!),
            ),
          );
        },
      ),
    );
  }
}

/// Place below the toolbar and any search controls. The route clips its
/// opaque scaffold to the same moving edge so the other list stays visible.
class MobileTabBody extends StatelessWidget {
  const MobileTabBody({super.key, required this.child}) : _detail = false;
  const MobileTabBody.detail({super.key, required this.child}) : _detail = true;
  final bool _detail;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route is! MobileTabRoute || AppLayout.isDesktop) return child;
    final dx =
        context.dependOnInheritedWidgetOfExactType<_TabOffset>()?.dx ?? 0;
    return Transform.translate(
      key: _detail ? null : route._body,
      offset: Offset(dx, 0),
      child: child,
    );
  }
}

class _TabOffset extends InheritedWidget {
  const _TabOffset({required this.dx, required super.child});
  final double dx;
  @override
  bool updateShouldNotify(_TabOffset oldWidget) => dx != oldWidget.dx;
}

class _TabClip extends CustomClipper<Path> {
  const _TabClip(this.body, this.dx, this.destination);
  final GlobalKey body;
  final double dx;
  final GlobalKey? destination;

  double _top(GlobalKey key) {
    final context = key.currentContext;
    final box = context?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return 0;
    final clip = context!.findAncestorRenderObjectOfType<RenderClipPath>();
    return box.localToGlobal(Offset.zero, ancestor: clip).dy;
  }

  @override
  Path getClip(Size size) {
    // On back, the outgoing route is above the destination. Keep the
    // destination's search row clear even if the old page had no search.
    final top = _top(body).clamp(
      destination == null ? 0.0 : _top(destination!).clamp(0.0, size.height),
      size.height,
    );
    final path = Path();
    if (destination == null) path.addRect(Rect.fromLTWH(0, 0, size.width, top));
    path.addRect(
      Rect.fromLTWH(dx * size.width, top, size.width, size.height - top),
    );
    return path;
  }

  @override
  bool shouldReclip(_TabClip oldClipper) => true;
}
