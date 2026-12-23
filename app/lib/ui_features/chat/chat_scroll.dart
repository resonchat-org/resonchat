// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Transcript scrolling for a reverse ListView.builder (newest at min extent).
//
// Off-screen children have no RenderObject, so a [GlobalKey] alone cannot jump
// to a reply or unread divider. Approximate by ascending row index, then
// [bringKeyedIntoView] once the key mounts. Never force a center alignment:
// a message already at the bottom must stay at the bottom.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:resonchat/ui_core/theme/motion.dart';

/// Coordinates automatic jumps and user input on the reversed transcript.
class TranscriptScrollController extends ScrollController {
  TranscriptScrollController({
    required this.onManualScroll,
    required this.onOlder,
  });

  final VoidCallback onManualScroll;
  final VoidCallback onOlder;
  int _generation = 0;

  bool get _hasLayout => hasClients && position.hasContentDimensions;

  /// The read marker and the jump button use the same distance threshold.
  bool get nearLatest => _hasLayout && position.extentBefore < 80;

  /// A new target, user gesture or disposal invalidates all pending frames.
  bool Function() beginJump() {
    final generation = ++_generation;
    return () => generation == _generation;
  }

  /// Only user-driven motion can request history. A jump to the unread
  /// divider can hit the oldest edge while estimating a variable-height row.
  bool handleNotification(ScrollNotification notification) {
    if (notification.depth != 0 || !hasClients) return false;
    if ((notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle)) {
      _generation++;
      onManualScroll();
    }
    final metrics = notification.metrics;
    if (metrics.pixels < metrics.maxScrollExtent - 48) return false;
    final movingOlder =
        notification is ScrollUpdateNotification &&
        (notification.scrollDelta ?? 0) > 0 &&
        position.userScrollDirection == ScrollDirection.reverse;
    final pullingAtEdge =
        notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll > 0;
    if (movingOlder || pullingAtEdge) onOlder();
    return false;
  }

  @override
  void detach(ScrollPosition position) {
    // A replacement transcript must not inherit the old viewport's jumps.
    _generation++;
    super.detach(position);
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }
}

/// A request made from a post-frame callback needs a new frame even when
/// no further timeline updates arrive.
void _afterLayout(VoidCallback callback) {
  final scheduler = SchedulerBinding.instance;
  scheduler.addPostFrameCallback((_) => callback());
  scheduler.ensureVisualUpdate();
}

/// Scrolls the least amount so [key] is fully visible.
///
/// Uses leading/trailing [RenderAbstractViewport.getOffsetToReveal] rather
/// than a fixed mid-viewport alignment (which pulled bottom rows into the
/// center). Returns false when [key] has no layout yet.
bool bringKeyedIntoView(
  ScrollController controller,
  GlobalKey key, {
  bool animate = true,
  Duration duration = kMotionBase,
}) {
  final target = key.currentContext;
  if (target == null || !controller.hasClients) return false;
  final renderObject = target.findRenderObject();
  if (renderObject == null || !renderObject.attached) return false;
  final viewport = RenderAbstractViewport.maybeOf(renderObject);
  if (viewport == null) return false;

  final leading = viewport.getOffsetToReveal(renderObject, 0.0).offset;
  final trailing = viewport.getOffsetToReveal(renderObject, 1.0).offset;
  final minEdge = math.min(leading, trailing);
  final maxEdge = math.max(leading, trailing);
  final position = controller.position;
  final current = position.pixels;

  // Already fully visible in the scroll range that keeps the child on screen.
  if (current >= minEdge - 0.5 && current <= maxEdge + 0.5) {
    return true;
  }

  // Pick the nearest edge so we never drag a bottom row up into the center.
  final targetOffset = (current - minEdge).abs() <= (current - maxEdge).abs()
      ? minEdge
      : maxEdge;
  final offset = targetOffset.clamp(
    position.minScrollExtent,
    position.maxScrollExtent,
  );
  if ((offset - current).abs() <= 0.5) return true;

  if (animate && (offset - current).abs() < _shortAnimatePx(position)) {
    unawaited(
      controller.animateTo(offset, duration: duration, curve: kMotionBaseCurve),
    );
  } else {
    controller.jumpTo(offset);
  }
  return true;
}

double _shortAnimatePx(ScrollPosition position) {
  final viewport = position.viewportDimension;
  if (viewport <= 0) return 600;
  return viewport * 1.5;
}

/// Ascending row 0 (oldest) → near max; last row (newest) → near min.
double _estimatedRowOffset({
  required ScrollController controller,
  required int rowIndex,
  required int rowCount,
}) {
  if (!controller.hasClients) return 0;
  final position = controller.position;
  final min = position.minScrollExtent;
  final max = position.maxScrollExtent;
  if (rowCount <= 1) return min;
  final fraction = (rowIndex / (rowCount - 1)).clamp(0.0, 1.0);
  return (max - (max - min) * fraction).clamp(min, max);
}

/// Finds the target in the current layout on each pass. History, activity
/// rows and unread markers can all change while a target is off screen.
void scrollToRow({
  required TranscriptScrollController controller,
  required GlobalKey key,
  required ({int? index, int count}) Function() locate,
  bool animate = true,
  int maxAttempts = 32,
  VoidCallback? onDone,
}) {
  final isCurrent = controller.beginJump();
  void place(int attempt) {
    if (!isCurrent() || !controller._hasLayout) return;
    final (:index, :count) = locate();
    if (index == null ||
        count == 0 ||
        bringKeyedIntoView(controller, key, animate: animate && attempt <= 1)) {
      onDone?.call();
      return;
    }
    final next = _estimatedRowOffset(
      controller: controller,
      rowIndex: index,
      rowCount: count,
    );
    // Do not leave an unchanged estimate queued for an unrelated rebuild.
    if (attempt >= maxAttempts || (controller.offset - next).abs() <= 0.5) {
      onDone?.call();
      return;
    }
    controller.jumpTo(next);
    _afterLayout(() => place(attempt + 1));
  }

  _afterLayout(() => place(0));
}

/// The newest end of a reverse list stays at the minimum extent as rows
/// arrive. A single move after layout is sufficient, including after sends.
void scrollToLatest({
  required TranscriptScrollController controller,
  bool animate = true,
  VoidCallback? onDone,
}) {
  final isCurrent = controller.beginJump();
  _afterLayout(() async {
    if (!isCurrent() || !controller._hasLayout) return;
    final position = controller.position;
    final distance = position.extentBefore;
    if (distance > 0.5) {
      if (animate && distance <= _shortAnimatePx(position)) {
        await position.animateTo(
          position.minScrollExtent,
          duration: Duration(
            milliseconds: (160 + distance * 0.2).clamp(160, 280).round(),
          ),
          curve: kMotionBaseCurve,
        );
      } else {
        position.jumpTo(position.minScrollExtent);
      }
    }
    if (isCurrent()) onDone?.call();
  });
}
