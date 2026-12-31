// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Transcript scrolling for a reverse ListView.builder (newest at min extent).
//
// Off-screen children have no RenderObject, so a [GlobalKey] alone cannot jump
// to a reply or unread divider. Approximate by ascending row index, then
// use the nearest visible edge once the key mounts. Never force a center alignment:
// a message already at the bottom must stay at the bottom.

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:resonchat/ui_core/theme/motion.dart';

bool canReadTranscript(BuildContext context) =>
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
    ModalRoute.isCurrentOf(context) != false &&
    TickerMode.valuesOf(context).enabled;

/// Keep the first visible row in place when newer rows change height or
/// move. The delegate must identify rows with stable keys and an index lookup.
class TranscriptList extends ListView {
  TranscriptList({
    super.key,
    required TranscriptScrollController controller,
    required super.itemCount,
    required super.itemBuilder,
    required super.findChildIndexCallback,
    super.padding,
    ScrollPhysics? physics,
  }) : _scroll = controller,
       super.builder(
         controller: controller,
         reverse: true,
         physics: const AlwaysScrollableScrollPhysics().applyTo(physics),
       );

  final TranscriptScrollController _scroll;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _scroll._handleEdgeWheel,
    child: NotificationListener<ScrollNotification>(
      onNotification: _scroll._handleNotification,
      child: super.build(context),
    ),
  );

  @override
  Widget buildChildLayout(BuildContext context) =>
      _TranscriptSliver(key: _scroll._sliverKey, delegate: childrenDelegate);
}

class _TranscriptSliver extends SliverList {
  const _TranscriptSliver({required super.key, required super.delegate});

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderTranscript(childManager: context as SliverMultiBoxAdaptorElement);
}

class _RenderTranscript extends RenderSliverList {
  _RenderTranscript({required super.childManager});

  final _visible = <RenderBox, double>{};

  /// Indices include the cache on both sides of the viewport.
  ({int first, int last})? get laidOutRange {
    if (firstChild == null) return null;
    return (first: indexOf(firstChild!), last: indexOf(lastChild!));
  }

  /// Reverse-list indices, newest first. Unlike [laidOutRange], cache rows
  /// and rows entirely behind the glass chrome are not on screen. A tall
  /// message need only intersect the unobscured viewport.
  List<int> visibleRows(double top, double bottom) {
    final result = <int>[];
    for (var row = firstChild; row != null; row = childAfter(row)) {
      final y = row.localToGlobal(Offset.zero).dy;
      if (y + row.size.height <= top) break;
      if (y < bottom && row.size.height > 0) result.add(indexOf(row));
    }
    return result;
  }

  @override
  void performLayout() {
    super.performLayout();
    final start = constraints.scrollOffset;
    if (geometry!.scrollOffsetCorrection != null || start <= 0) {
      _visible.clear();
      return;
    }

    // Compare content offsets, never screen coordinates or estimated total
    // height. A wheel delta in this same layout must pass through unchanged.
    for (final entry in _visible.entries) {
      final row = entry.key;
      if (row.parent != this ||
          (row.parentData! as SliverMultiBoxAdaptorParentData).keptAlive) {
        continue;
      }
      final shift = childScrollOffset(row)! - entry.value;
      if (shift.abs() > precisionErrorTolerance) {
        geometry = SliverGeometry(
          scrollOffsetCorrection: math.max(-start, shift),
        );
        _visible.clear();
        return;
      }
      break;
    }

    _visible.clear();
    final end = start + constraints.remainingPaintExtent;
    for (var row = firstChild; row != null; row = childAfter(row)) {
      final offset = childScrollOffset(row)!;
      if (offset >= end) break;
      if (offset + paintExtentOf(row) > start) _visible[row] = offset;
    }
  }
}

/// Coordinates automatic jumps and user input on the reversed transcript.
class TranscriptScrollController extends ScrollController {
  TranscriptScrollController({
    required this.onManualScroll,
    required this.onOlder,
  });

  final VoidCallback onManualScroll;
  final VoidCallback onOlder;
  int _generation = 0;
  bool _positioning = false;
  final _sliverKey = GlobalKey();

  bool get _hasLayout => hasClients && position.hasContentDimensions;

  /// Jump button affordance and legacy Matrix read threshold, not visibility.
  bool get nearLatest => _hasLayout && _atLatest;
  bool get _atLatest => position.extentBefore < 80;
  double? get readingOffset => _hasLayout && !_atLatest ? offset : null;

  /// Inspect only the completed layout. The Scaffold normally resizes for
  /// the IME; the global keyboard edge also covers a pending metrics change.
  ({bool atEnd, List<int> indices})? readViewport({
    double? keyboardTop,
    double? composerHeight,
    double? headerHeight,
  }) {
    if (!_hasLayout || _positioning || position.viewportDimension <= 0) {
      return null;
    }
    final context = _sliverKey.currentContext;
    final sliver = context?.findRenderObject() as _RenderTranscript?;
    if (context == null ||
        sliver == null ||
        !sliver.attached ||
        sliver.firstChild == null ||
        sliver.geometry?.visible != true) {
      return null;
    }
    final RenderObject? viewport = RenderAbstractViewport.maybeOf(sliver);
    if (viewport is! RenderBox || !viewport.hasSize) return null;
    final list = context.findAncestorWidgetOfExactType<TranscriptList>();
    final padding =
        list?.padding?.resolve(Directionality.of(context)) ?? EdgeInsets.zero;
    // Mobile chrome measures itself after layout and updates the list padding
    // on the next frame. Never acknowledge rows under an expanding composer.
    if ((composerHeight ?? 0) > padding.bottom ||
        (headerHeight ?? 0) > padding.top) {
      return null;
    }
    final origin = viewport.localToGlobal(Offset.zero).dy;
    final top = origin + padding.top;
    final end = origin + viewport.size.height - padding.bottom;
    final bottom = math.min(end, keyboardTop ?? end);
    if (bottom <= top) return null;
    final indices = sliver.visibleRows(top, bottom);
    if (indices.isEmpty) return null;
    return (
      atEnd: position.extentBefore <= precisionErrorTolerance && bottom == end,
      indices: indices,
    );
  }

  /// Every explicit destination uses the same bounds, animation and
  /// cancellation rules. Long jumps should not build all intervening rows.
  Future<void> _moveTo(double target, {required bool animate}) async {
    final p = position;
    final next = target.clamp(p.minScrollExtent, p.maxScrollExtent);
    final distance = (next - p.pixels).abs();
    if (distance <= 0.5) return;
    if (!animate || distance > p.viewportDimension * 1.5) {
      p.jumpTo(next);
      return;
    }
    await p.animateTo(
      next,
      duration: Duration(
        milliseconds: (160 + distance * 0.2).clamp(160, 280).round(),
      ),
      curve: kMotionBaseCurve,
    );
  }

  /// Without a saved reading offset the destination is the newest row.
  void scrollToPosition({
    double? savedOffset,
    bool animate = true,
    VoidCallback? onDone,
  }) {
    final isCurrent = beginJump();
    _afterLayout(() async {
      if (!isCurrent() || !_hasLayout) return;
      await _moveTo(savedOffset ?? position.minScrollExtent, animate: animate);
      if (isCurrent()) {
        _positioning = false;
        onDone?.call();
      }
    });
  }

  /// Finds the target in the current layout on each pass. History, activity
  /// rows and unread markers can all change while a target is off screen.
  void scrollToRow({
    required GlobalKey key,
    required ({int? index, int count}) Function() locate,
    bool animate = true,
    int maxAttempts = 32,
    VoidCallback? onDone,
  }) {
    final isCurrent = beginJump();
    final search = _RowSearch();
    Future<void> place(int attempt) async {
      if (!isCurrent() || !_hasLayout) return;
      final (:index, :count) = locate();
      if (index == null || count == 0) return;
      final target = _revealOffset(key, offset);
      if (target != null) {
        await _moveTo(target, animate: animate && attempt <= 1);
        if (isCurrent()) {
          _positioning = false;
          onDone?.call();
        }
        return;
      }
      if (attempt >= maxAttempts) return;
      final sliver =
          _sliverKey.currentContext?.findRenderObject() as _RenderTranscript?;
      final range = sliver?.laidOutRange;
      if (range == null) return;
      final next = search.nextOffset(position, count - 1 - index, count, range);
      if (next == null) return;
      jumpTo(next);
      _afterLayout(() => place(attempt + 1));
    }

    _afterLayout(() => place(0));
  }

  /// A new target, user gesture or disposal invalidates all pending frames.
  bool Function() beginJump() {
    _positioning = true;
    final generation = ++_generation;
    return () => generation == _generation;
  }

  // Scrollable emits no update when a wheel is already at the limit.
  // Let nested scrollables that can consume the event take it first.
  void _handleEdgeWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dy >= 0 ||
        !_hasLayout ||
        position.extentAfter > 0) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _manualScroll();
      onOlder();
    });
  }

  void _manualScroll() {
    _generation++;
    _positioning = false;
    onManualScroll();
  }

  /// Only user-driven motion can request history. A jump to the unread
  /// divider can hit the oldest edge while estimating a variable-height row.
  bool _handleNotification(ScrollNotification notification) {
    if (notification.depth != 0 || !hasClients) return false;
    if ((notification is ScrollStartNotification &&
            notification.dragDetails != null) ||
        (notification is UserScrollNotification &&
            notification.direction != ScrollDirection.idle)) {
      _manualScroll();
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
    _positioning = false;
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

/// Keep the row in the readable part of the reversed list. On mobile the
/// header and composer cover the viewport up to the list's padding.
double? _revealOffset(GlobalKey key, double current) {
  final context = key.currentContext;
  if (context == null) return null;
  final row = context.findRenderObject();
  if (row == null || !row.attached) return null;
  final viewport = RenderAbstractViewport.maybeOf(row);
  if (viewport == null) return null;
  final list = context.findAncestorWidgetOfExactType<TranscriptList>();
  final padding =
      list?.padding?.resolve(Directionality.of(context)) ?? EdgeInsets.zero;
  final leading = viewport.getOffsetToReveal(row, 0).offset - padding.bottom;
  final trailing = viewport.getOffsetToReveal(row, 1).offset + padding.top;
  return current.clamp(
    math.min(leading, trailing),
    math.max(leading, trailing),
  );
}

/// Start with a proportional jump. Clusters of short and tall messages
/// can put that estimate many screens away, so bisect the remaining range
/// using the actual rows mounted after each jump.
class _RowSearch {
  int? _target;
  double? _lower, _upper;

  double? nextOffset(
    ScrollPosition position,
    int target,
    int count,
    ({int first, int last}) range,
  ) {
    if (count <= 1 || target < 0 || target >= count) return null;
    final firstEstimate = _target != target;
    if (firstEstimate) {
      _target = target;
      _lower = _upper = null;
    }
    final current = position.pixels;
    if (target < range.first) {
      _upper = current;
    } else if (target > range.last) {
      _lower = current;
    } else {
      return null;
    }
    final min = _lower ?? position.minScrollExtent;
    final max = math.min(_upper ?? double.infinity, position.maxScrollExtent);
    if (max - min <= 0.5) return null;
    if (firstEstimate) {
      final fraction = target / (count - 1);
      final estimate =
          position.minScrollExtent +
          (position.maxScrollExtent - position.minScrollExtent) * fraction;
      if (estimate >= min &&
          estimate <= max &&
          (current - estimate).abs() > 0.5) {
        return estimate;
      }
    }
    return (min + max) / 2;
  }
}
