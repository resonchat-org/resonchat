// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Material 3 Expressive motion standard.
//
// Android's M3 Expressive motion scheme is spring-based:
//   spatial  — position/size/shape, may bounce (damping 0.6 / 0.8)
//   effects  — opacity/colour, critically damped (damping 1.0)
// Fast/default/slow spatial springs use stiffness 800 / 380 / 200; effects
// use 3800 / 1600 / 800. Flutter implicit animations still take a Duration
// and Curve, so [Md3SpringCurve] evaluates the closed-form spring response
// over the matching MD3E duration.

import 'dart:math' as math;

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';

/// Closed-form spring curve with MD3 Expressive physics.
class Md3SpringCurve extends Curve {
  const Md3SpringCurve({
    required this.stiffness,
    required this.dampingRatio,
    required this.duration,
  });

  final double stiffness;

  /// 1.0 = critically damped (no bounce), <1 = expressive overshoot.
  final double dampingRatio;
  final Duration duration;

  @override
  double transformInternal(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    final seconds = duration.inMicroseconds / Duration.microsecondsPerSecond;
    final time = t * seconds;
    final omega = math.sqrt(stiffness);
    if ((dampingRatio - 1.0).abs() < 1e-4) {
      final value = 1 - (1 + omega * time) * math.exp(-omega * time);
      return value;
    }
    final zeta = dampingRatio.clamp(0.05, 1.0);
    final decay = zeta * omega;
    final damped = omega * math.sqrt(1 - zeta * zeta);
    final value =
        1 -
        math.exp(-decay * time) *
            (math.cos(damped * time) +
                (decay / damped) * math.sin(damped * time));
    return value;
  }
}

/// MD3 Expressive motion tokens (spatial + effects springs).
abstract final class Md3Motion {
  // Spatial springs (position, size, shape — may overshoot).
  static const Duration fastSpatialDuration = Duration(milliseconds: 350);
  static const Duration defaultSpatialDuration = Duration(milliseconds: 500);
  static const Duration slowSpatialDuration = Duration(milliseconds: 650);

  // Effects springs (opacity, colour — critically damped, no overshoot).
  static const Duration fastEffectsDuration = Duration(milliseconds: 150);
  static const Duration defaultEffectsDuration = Duration(milliseconds: 250);
  static const Duration slowEffectsDuration = Duration(milliseconds: 400);

  static const Md3SpringCurve fastSpatial = Md3SpringCurve(
    stiffness: 800,
    dampingRatio: 0.6,
    duration: fastSpatialDuration,
  );
  static const Md3SpringCurve defaultSpatial = Md3SpringCurve(
    stiffness: 380,
    dampingRatio: 0.8,
    duration: defaultSpatialDuration,
  );
  static const Md3SpringCurve slowSpatial = Md3SpringCurve(
    stiffness: 200,
    dampingRatio: 0.8,
    duration: slowSpatialDuration,
  );

  static const Md3SpringCurve fastEffects = Md3SpringCurve(
    stiffness: 3800,
    dampingRatio: 1.0,
    duration: fastEffectsDuration,
  );
  static const Md3SpringCurve defaultEffects = Md3SpringCurve(
    stiffness: 1600,
    dampingRatio: 1.0,
    duration: defaultEffectsDuration,
  );
  static const Md3SpringCurve slowEffects = Md3SpringCurve(
    stiffness: 800,
    dampingRatio: 1.0,
    duration: slowEffectsDuration,
  );

  /// Android Compose `MotionScheme.expressive()` spring descriptions for
  /// physics-driven widgets (e.g. the navigation dock).
  static const SpringDescription fastSpatialSpring = SpringDescription(
    mass: 1,
    stiffness: 800,
    damping: 33.94112549695428,
  );
  static const SpringDescription defaultSpatialSpring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 31.18974190466813,
  );
  static const SpringDescription slowSpatialSpring = SpringDescription(
    mass: 1,
    stiffness: 200,
    damping: 22.627416997969522,
  );
  static const SpringDescription fastEffectsSpring = SpringDescription(
    mass: 1,
    stiffness: 3800,
    damping: 123.28828005937953,
  );
  static const SpringDescription defaultEffectsSpring = SpringDescription(
    mass: 1,
    stiffness: 1600,
    damping: 80,
  );
  static const SpringDescription slowEffectsSpring = SpringDescription(
    mass: 1,
    stiffness: 800,
    damping: 56.5685424949238,
  );
}

/// Backwards-compatible duration aliases mapped to MD3E effects springs.
const Duration kMotionFast = Md3Motion.fastEffectsDuration; // 150ms
const Duration kMotionBase = Md3Motion.defaultEffectsDuration; // 250ms
const Duration kMotionSlow = Md3Motion.slowEffectsDuration; // 400ms

/// Matching curves for the durations above.
const Curve kMotionFastCurve = Md3Motion.fastEffects;
const Curve kMotionBaseCurve = Md3Motion.defaultEffects;
const Curve kMotionSlowCurve = Md3Motion.slowEffects;

/// Spatial curves for movement/size/shape transitions.
const Curve kMotionSpatialFast = Md3Motion.fastSpatial;
const Curve kMotionSpatialBase = Md3Motion.defaultSpatial;
const Curve kMotionSpatialSlow = Md3Motion.slowSpatial;

/// Generic curve used by existing colour/small-state animations.
const Curve kMotionStandard = Md3Motion.defaultEffects;

/// Entering content: MD3E effects spring (critically damped).
const Curve kMotionEnter = Md3Motion.defaultEffects;

/// Leaving content: quick effects spring.
const Curve kMotionExit = Md3Motion.fastEffects;

/// Playful spatial overshoot for small surfaces (badges, reaction chips,
/// press scales). Never use on opacity — spatial springs may exceed 1.
const Curve kMotionExpressive = Md3Motion.fastSpatial;

/// Text/content replacement. The old child is gone before the new one starts
/// fading in, so two different strings never paint on top of each other.
const Curve kMotionSwapOut = Interval(0.0, 0.35, curve: kMotionExit);
const Curve kMotionSwapIn = Interval(0.35, 1.0, curve: kMotionEnter);

/// MD3E spatial duration counterparts for widgets that need a Duration.
const Duration kMotionSpatialFastDuration = Md3Motion.fastSpatialDuration;
const Duration kMotionSpatialBaseDuration = Md3Motion.defaultSpatialDuration;
const Duration kMotionSpatialSlowDuration = Md3Motion.slowSpatialDuration;

/// [duration], or zero when the platform asks for reduced motion.
Duration motionDuration(BuildContext context, Duration duration) =>
    (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
    ? Duration.zero
    : duration;

/// [curve], or linear when reduced motion is requested (so a zero-duration
/// animation lands directly on its end state).
Curve motionCurve(BuildContext context, Curve curve) =>
    (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
    ? Curves.linear
    : curve;

/// Outgoing children may still paint while fading, but only the incoming
/// control should accept taps, keyboard focus and accessibility actions.
AnimatedSwitcherLayoutBuilder switcherLayout({
  AlignmentGeometry alignment = Alignment.center,
}) =>
    (current, previous) => Stack(
      alignment: alignment,
      children: [
        for (final child in previous)
          IgnorePointer(
            child: ExcludeFocus(child: ExcludeSemantics(child: child)),
          ),
        ?current,
      ],
    );

/// An inline surface that grows, shrinks, and fades as [visible] changes.
class MotionCollapse extends StatelessWidget {
  const MotionCollapse({
    super.key,
    required this.visible,
    required this.child,
    this.axis = Axis.vertical,
    this.duration = kMotionBase,
  });

  final bool visible;
  final Widget child;
  final Axis axis;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: motionDuration(context, duration),
      switchInCurve: motionCurve(context, kMotionEnter),
      switchOutCurve: motionCurve(context, kMotionExit),
      layoutBuilder: switcherLayout(),
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: SizeTransition(
            sizeFactor: animation,
            axis: axis,
            fixedCrossAxisSizeFactor: 1.0,
            alignment: axis == Axis.vertical
                ? Alignment.topCenter
                : Alignment.centerLeft,
            child: child,
          ),
        );
      },
      child: visible
          ? KeyedSubtree(key: const ValueKey('visible'), child: child)
          : const SizedBox.shrink(key: ValueKey('hidden')),
    );
  }
}

/// Standard Material page transition backed by `package:animations`.
///
/// Pages with a spatial/navigational relationship share the horizontal axis
/// (SharedAxis), which matches Android/desktop navigation and keeps the
/// outgoing page visible while the incoming page settles.
const Duration kPageTransitionDuration = Duration(milliseconds: 300);
const Duration kPageReverseTransitionDuration = Duration(milliseconds: 250);

/// Desktop apps switch pages and tasks without transition animations.
class InstantPageTransitionsBuilder extends PageTransitionsBuilder {
  const InstantPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder({
    this.transitionType = SharedAxisTransitionType.horizontal,
  });

  final SharedAxisTransitionType transitionType;

  @override
  Duration get transitionDuration => kPageTransitionDuration;

  @override
  Duration get reverseTransitionDuration => kPageReverseTransitionDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    return SharedAxisTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      transitionType: transitionType,
      fillColor: Theme.of(context).colorScheme.surface,
      child: child,
    );
  }
}

/// Layout for [PageTransitionSwitcher] that keeps outgoing content aligned
/// with the incoming surface instead of recentering it in a Stack.
PageTransitionSwitcherLayoutBuilder pageTransitionLayout({
  AlignmentGeometry alignment = Alignment.topLeft,
}) =>
    (entries) => Stack(alignment: alignment, children: entries);

/// Page route with an explicit animations-package transition. Top-level tabs
/// use fade-through; detail pages use shared-axis horizontal.
class AppPageRoute<T> extends MaterialPageRoute<T> {
  AppPageRoute({
    required super.builder,
    super.settings,
    this.transitionType = SharedAxisTransitionType.horizontal,
    this.fadeThrough = false,
  });

  final SharedAxisTransitionType transitionType;
  final bool fadeThrough;

  @override
  Duration get transitionDuration => kPageTransitionDuration;

  @override
  Duration get reverseTransitionDuration => kPageReverseTransitionDuration;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ??
        false || AppLayout.of(context) == AppLayout.desktop) {
      return child;
    }
    if (fadeThrough) {
      return FadeThroughTransition(
        animation: animation,
        secondaryAnimation: secondaryAnimation,
        fillColor: Theme.of(context).colorScheme.surface,
        child: child,
      );
    }
    return SharedAxisTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      transitionType: transitionType,
      fillColor: Theme.of(context).colorScheme.surface,
      child: child,
    );
  }
}

/// Keeps an [IndexedStack]'s tab state alive while applying the standard
/// fade-through transition when the selected index changes.
class FadeThroughIndexedStack extends StatefulWidget {
  const FadeThroughIndexedStack({
    super.key,
    required this.index,
    required this.children,
    this.sizing = StackFit.loose,
  });

  final int index;
  final List<Widget> children;
  final StackFit sizing;

  @override
  State<FadeThroughIndexedStack> createState() =>
      _FadeThroughIndexedStackState();
}

class _FadeThroughIndexedStackState extends State<FadeThroughIndexedStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: kMotionBase,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = motionDuration(context, kMotionBase);
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant FadeThroughIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeThroughTransition(
      animation: _controller,
      secondaryAnimation: kAlwaysDismissedAnimation,
      fillColor: Theme.of(context).colorScheme.surface,
      child: IndexedStack(
        index: widget.index,
        sizing: widget.sizing,
        children: widget.children,
      ),
    );
  }
}

/// One-shot entrance built from the shared-axis transition: content fades in
/// while settling from below. Reduced motion jumps straight to the end state.
class MotionEntrance extends StatefulWidget {
  const MotionEntrance({
    super.key,
    required this.child,
    this.animate = true,
    this.duration = kPageTransitionDuration,
    this.delay = Duration.zero,
  });

  final Widget child;
  final bool animate;
  final Duration duration;
  final Duration delay;

  @override
  State<MotionEntrance> createState() => _MotionEntranceState();
}

class _MotionEntranceState extends State<MotionEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration + widget.delay,
    value: 1,
  );
  late final Animation<double> _animation = _controller.drive(
    CurveTween(
      curve: Interval(
        widget.duration == Duration.zero
            ? 0
            : widget.delay.inMicroseconds /
                  (widget.duration + widget.delay).inMicroseconds,
        1,
      ),
    ),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if ((MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
        AppLayout.of(context) == AppLayout.desktop) {
      if (!_controller.isCompleted) _controller.value = 1;
      return;
    }
    if (_started) return;
    _started = true;
    if (!widget.animate) return;
    _controller.value = 0;
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animate || AppLayout.of(context) == AppLayout.desktop) {
      return widget.child;
    }
    return SharedAxisTransition(
      animation: _animation,
      secondaryAnimation: kAlwaysDismissedAnimation,
      transitionType: SharedAxisTransitionType.vertical,
      fillColor: Colors.transparent,
      child: widget.child,
    );
  }
}
