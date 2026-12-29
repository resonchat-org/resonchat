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
  _TabSlide? _slide;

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
    final slide = _TabSlide(
      animation,
      to,
      forward: newIndex > oldIndex,
      back: back,
    );
    from._start(slide);
    to._start(slide);
  }

  void _start(_TabSlide slide) {
    _slide?.animation.removeStatusListener(_finish);
    _slide = slide;
    slide.animation.addStatusListener(_finish);
    changedInternalState();
  }

  void _finish(AnimationStatus status) {
    if (status.isAnimating) return;
    _slide?.animation.removeStatusListener(_finish);
    _slide = null;
    changedInternalState();
  }

  @override
  void dispose() {
    _slide?.animation.removeStatusListener(_finish);
    super.dispose();
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final slide = _slide;
    if (slide == null) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    final incoming = identical(this, slide.destination);
    if (MediaQuery.disableAnimationsOf(context)) {
      // A push covers the old page only after Hero measurement finishes.
      return Offstage(offstage: !incoming && slide.back, child: child);
    }
    // Only the upper route needs a moving clip. The lower route paints
    // an uninterrupted background, even when the two headers differ in height.
    return LayoutBuilder(
      builder: (_, bounds) => IgnorePointer(
        child: ClipPath(
          clipBehavior: Clip.hardEdge,
          clipper: _TabClip(_body, slide, incoming),
          child: _TabOffset(
            slide: slide,
            incoming: incoming,
            width: bounds.maxWidth,
            child: child,
          ),
        ),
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
    final motion = context.dependOnInheritedWidgetOfExactType<_TabOffset>();
    return AnimatedBuilder(
      key: _detail ? null : route._body,
      animation: motion?.slide.animation ?? kAlwaysCompleteAnimation,
      child: RepaintBoundary(child: child),
      builder: (_, pane) => Transform.translate(
        offset: Offset(
          motion?.slide.offset(motion.width, incoming: motion.incoming) ?? 0,
          0,
        ),
        child: pane,
      ),
    );
  }
}

class _TabOffset extends InheritedWidget {
  const _TabOffset({
    required this.slide,
    required this.incoming,
    required this.width,
    required super.child,
  });
  final _TabSlide slide;
  final bool incoming;
  final double width;
  @override
  bool updateShouldNotify(_TabOffset oldWidget) =>
      slide != oldWidget.slide ||
      incoming != oldWidget.incoming ||
      width != oldWidget.width;
}

class _TabClip extends CustomClipper<Path> {
  _TabClip(this.body, this.slide, this.incoming)
    : super(reclip: slide.animation);
  final GlobalKey body;
  final _TabSlide slide;
  final bool incoming;

  double _top(GlobalKey key) {
    final context = key.currentContext;
    final box = context?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return 0;
    final clip = context!.findAncestorRenderObjectOfType<RenderClipPath>();
    return box.localToGlobal(Offset.zero, ancestor: clip).dy;
  }

  @override
  Path getClip(Size size) {
    // Flutter measures a new route offstage for Hero flights. Until it
    // paints, the source still owns the whole viewport, including its header.
    if (slide.destination.offstage) return Path()..addRect(Offset.zero & size);
    final header = incoming ? 0.0 : _top(slide.destination._body);
    final top = _top(body).clamp(header.clamp(0.0, size.height), size.height);
    final upper = incoming != slide.back;
    final dx = upper ? slide.offset(size.width, incoming: incoming) : 0.0;
    final path = Path();
    if (incoming) path.addRect(Rect.fromLTWH(0, 0, size.width, top));
    path.addRect(Rect.fromLTWH(dx, top, size.width, size.height - top));
    return path;
  }

  @override
  bool shouldReclip(_TabClip oldClipper) => true;
}

/// Two full-width panes share one moving edge. The route or pane host owns
/// the clock. Direction is fixed at the start, including the last reverse frame.
class _TabSlide {
  const _TabSlide(
    this.animation,
    this.destination, {
    required this.forward,
    required this.back,
  });

  final Animation<double> animation;
  final MobileTabRoute destination;
  final bool forward;
  final bool back;

  double offset(double width, {required bool incoming}) {
    final progress = Curves.easeInOutCubic.transform(
      back ? 1 - animation.value : animation.value,
    );
    final edge = (forward ? 1 - progress : progress) * width;
    return incoming == forward ? edge : edge - width;
  }
}
