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

import 'package:material_ui/material_ui.dart';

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

/// MD3 Expressive page transition: incoming page rises gently with spatial
/// spring + fade; outgoing page drifts back with a subtle scale/fade.
class Md3PageTransitionsBuilder extends PageTransitionsBuilder {
  const Md3PageTransitionsBuilder();

  @override
  Duration get transitionDuration => Md3Motion.defaultSpatialDuration;

  @override
  Duration get reverseTransitionDuration => Md3Motion.fastSpatialDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    final enter = CurvedAnimation(
      parent: animation,
      curve: Md3Motion.defaultSpatial,
      reverseCurve: Md3Motion.fastSpatial.flipped,
    );
    final exit = CurvedAnimation(
      parent: secondaryAnimation,
      curve: Md3Motion.fastSpatial,
      reverseCurve: Md3Motion.fastSpatial,
    );
    final fadeIn = CurvedAnimation(
      parent: animation,
      curve: Md3Motion.defaultEffects,
      reverseCurve: Md3Motion.fastEffects,
    );
    final fadeOut = CurvedAnimation(
      parent: secondaryAnimation,
      curve: Md3Motion.fastEffects,
      reverseCurve: Md3Motion.fastEffects,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: Offset.zero,
        end: const Offset(-0.025, 0),
      ).animate(exit),
      child: FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0.86).animate(fadeOut),
        child: ScaleTransition(
          scale: Tween<double>(begin: 1, end: 0.985).animate(exit),
          child: FadeTransition(
            opacity: fadeIn,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1).animate(enter),
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.035),
                  end: Offset.zero,
                ).animate(enter),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
