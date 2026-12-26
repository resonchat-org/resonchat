// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:animations/animations.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

typedef AnchoredPanelRevealBuilder = Widget Function(
  BuildContext context,
  Alignment alignment,
  Widget child,
);

/// Desired origin in the usable overlay, after the panel has been measured.
typedef AnchoredPanelPosition = Offset Function(
  Rect target,
  Size bounds,
  Size panel,
);

/// Places scrollable content next to a trigger in overlay coordinates.
class AnchoredPanel extends StatelessWidget {
  const AnchoredPanel({
    super.key,
    required this.anchor,
    required this.animation,
    required this.child,
    this.preferSide = false,
    this.width,
    this.showTip = true,
    this.card = true,
    this.gap = 12,
    this.sideGap,
    this.alignSideStart = false,
    this.preferBelow = false,
    this.pointerPreferAbove = false,
    this.sizeToChild = false,
    this.pointerPlacementHeight,
    this.pointerPosition,
    this.revealBuilder,
  });

  final Rect anchor;
  final Animation<double> animation;
  final Widget child;
  final bool preferSide;
  final double? width;

  /// Draw the speech-bubble tip toward the anchor. Context menus keep false.
  final bool showTip;

  /// When false the child paints its own card(s), e.g. a reaction pill above
  /// the action card.
  final bool card;
  final double gap;

  /// Horizontal gap when opening beside the anchor; defaults to [gap].
  final double? sideGap;

  /// Align a side-anchored panel with the top of the anchor.
  final bool alignSideStart;

  /// Keep a context menu below a pointer when the content can fit there.
  final bool preferBelow;

  /// Attach the bottom of a pointer menu to the trigger when there is room
  /// for a scrollable menu above it.
  final bool pointerPreferAbove;

  /// Use [width] as a placement hint, leaving width to the child layout.
  final bool sizeToChild;

  /// Keep the pointer placement decision based on the resting menu height
  /// while a larger palette expands over the available space.
  final double? pointerPlacementHeight;

  /// Customize pointer placement while retaining safe-area and keyboard bounds.
  final AnchoredPanelPosition? pointerPosition;

  /// Overrides the default fade-scale reveal with the placement alignment.
  final AnchoredPanelRevealBuilder? revealBuilder;

  static bool pointerAttachedAbove(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PointerAttachment>()?.above ??
      false;

  /// Usable space below the trigger, excluding keyboard and safe-area insets.
  static double spaceBelowPointer(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PointerAttachment>()?.below ??
      double.infinity;

  @override
  Widget build(BuildContext context) {
    final insets =
        MediaQuery.paddingOf(context) +
        MediaQuery.viewInsetsOf(context) +
        const EdgeInsets.all(8);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: insets,
      child: LayoutBuilder(
        builder: (_, box) {
          final bounds = box.biggest;
          if (bounds.isEmpty) return const SizedBox.shrink();
          final target = anchor.translate(-insets.left, -insets.top);
          final panelChild = sizeToChild
              ? child
              : SizedBox(width: width, child: child);
          if (preferBelow || pointerPosition != null) {
            final attachAbove = pointerPreferAbove && target.top - gap >= 144;
            final panel = card
                ? CustomPaint(
                    painter: _PanelPainter(colors, null, .5),
                    child: Material(
                      type: MaterialType.transparency,
                      borderRadius: BorderRadius.circular(AppDimens.cardRadius),
                      clipBehavior: Clip.antiAlias,
                      child: panelChild,
                    ),
                  )
                : panelChild;
            final revealed =
                revealBuilder?.call(
                  context,
                  attachAbove ? Alignment.bottomCenter : Alignment.topLeft,
                  panel,
                ) ??
                FadeScaleTransition(animation: animation, child: panel);
            return CustomSingleChildLayout(
              delegate: _PointerMenuLayoutDelegate(
                target: target,
                gap: gap,
                sideGap: sideGap ?? gap,
                preferSide: preferSide,
                width: width,
                placementHeight: pointerPlacementHeight,
                position: pointerPosition,
                attachAbove: attachAbove,
              ),
              child: _PointerAttachment(
                above: attachAbove,
                below: (bounds.height - target.center.dy).clamp(
                  0.0,
                  bounds.height,
                ),
                child: revealed,
              ),
            );
          }
          final left = target.left;
          final right = bounds.width - target.right;
          final above = target.top;
          final below = bounds.height - target.bottom;
          final horizontal =
              preferSide &&
              width != null &&
              math.max(left, right) >= width! + (sideGap ?? gap);
          final space = horizontal
              ? math.max(left, right)
              : math.max(above, below);
          final attached =
              space >= 144 && target.overlaps(Offset.zero & bounds);
          final edge = horizontal
              ? (left > right ? AxisDirection.right : AxisDirection.left)
              : (above > below ? AxisDirection.down : AxisDirection.up);
          final offset = attached
              ? (horizontal ? bounds.width : bounds.height) -
                    space +
                    (horizontal ? (sideGap ?? gap) : gap)
              : 0.0;
          final fraction =
              (horizontal
                      ? target.center.dy / bounds.height
                      : target.center.dx / bounds.width)
                  .clamp(0.0, 1.0);
          final alignment = switch (edge) {
            AxisDirection.left => Alignment(
              -1,
              alignSideStart ? -1 : fraction * 2 - 1,
            ),
            AxisDirection.right => Alignment(
              1,
              alignSideStart ? -1 : fraction * 2 - 1,
            ),
            AxisDirection.up => Alignment(fraction * 2 - 1, -1),
            AxisDirection.down => Alignment(fraction * 2 - 1, 1),
          };
          final padding = switch (edge) {
            AxisDirection.left => EdgeInsets.only(left: offset),
            AxisDirection.right => EdgeInsets.only(right: offset),
            AxisDirection.up => EdgeInsets.only(top: offset),
            AxisDirection.down => EdgeInsets.only(bottom: offset),
          };
          final panel = card
              ? CustomPaint(
                  painter: _PanelPainter(
                    colors,
                    showTip && attached ? edge : null,
                    fraction,
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(AppDimens.cardRadius),
                    clipBehavior: Clip.antiAlias,
                    child: panelChild,
                  ),
                )
              : panelChild;
          final revealed =
              revealBuilder?.call(context, alignment, panel) ??
              FadeScaleTransition(animation: animation, child: panel);
          return Padding(
            padding: padding,
            child: Align(alignment: alignment, child: revealed),
          );
        },
      ),
    );
  }
}

class _PointerAttachment extends InheritedWidget {
  const _PointerAttachment({
    required this.above,
    required this.below,
    required super.child,
  });

  final bool above;
  final double below;

  @override
  bool updateShouldNotify(_PointerAttachment oldWidget) =>
      above != oldWidget.above || below != oldWidget.below;
}

class _PointerMenuLayoutDelegate extends SingleChildLayoutDelegate {
  const _PointerMenuLayoutDelegate({
    required this.target,
    required this.gap,
    required this.sideGap,
    required this.preferSide,
    required this.width,
    required this.placementHeight,
    required this.position,
    required this.attachAbove,
  });

  final Rect target;
  final double gap;
  final double sideGap;
  final bool preferSide;
  final double? width;
  final double? placementHeight;
  final AnchoredPanelPosition? position;
  final bool attachAbove;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: constraints.maxWidth,
        maxHeight: attachAbove
            ? math.min(target.top - gap, constraints.maxHeight)
            : constraints.maxHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final desired =
        position?.call(target, size, childSize) ??
        _defaultPosition(size, childSize);
    return Offset(
      desired.dx.clamp(0.0, math.max(0.0, size.width - childSize.width)),
      desired.dy.clamp(0.0, math.max(0.0, size.height - childSize.height)),
    );
  }

  Offset _defaultPosition(Size size, Size childSize) {
    final left = target.left;
    final right = size.width - target.right;
    final above = target.top;
    final below = size.height - target.bottom;
    final centeredLeft = target.center.dx - childSize.width / 2;
    final restingHeight = math.min(
      placementHeight ?? childSize.height,
      size.height,
    );
    final horizontal =
        preferSide &&
        width != null &&
        math.max(left, right) >= childSize.width + sideGap;
    if (!attachAbove &&
        !horizontal &&
        below < restingHeight + gap &&
        above < restingHeight + gap) {
      return Offset(centeredLeft, target.center.dy - childSize.height / 2);
    }
    final direction = attachAbove
        ? AxisDirection.up
        : horizontal
        ? (left > right ? AxisDirection.right : AxisDirection.left)
        : (below >= restingHeight + gap
              ? AxisDirection.down
              : AxisDirection.up);
    return switch (direction) {
      AxisDirection.left => Offset(
        target.left - sideGap - childSize.width,
        target.top,
      ),
      AxisDirection.right => Offset(target.right + sideGap, target.top),
      AxisDirection.up => Offset(
        centeredLeft,
        target.top - gap - childSize.height,
      ),
      AxisDirection.down => Offset(centeredLeft, target.bottom + gap),
    };
  }

  @override
  bool shouldRelayout(_PointerMenuLayoutDelegate oldDelegate) =>
      target != oldDelegate.target ||
      gap != oldDelegate.gap ||
      sideGap != oldDelegate.sideGap ||
      preferSide != oldDelegate.preferSide ||
      placementHeight != oldDelegate.placementHeight ||
      position != oldDelegate.position ||
      attachAbove != oldDelegate.attachAbove ||
      width != oldDelegate.width;
}

class _PanelPainter extends CustomPainter {
  const _PanelPainter(this.colors, this.edge, this.fraction);
  final ColorScheme colors;
  final AxisDirection? edge;
  final double fraction;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = _panelOutline(Offset.zero & size, edge, fraction);
    canvas.drawShadow(outline, colors.shadow.withValues(alpha: .32), 5, false);
    canvas.drawPath(outline, Paint()..color = colors.surfaceContainerHigh);
    canvas.drawPath(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = colors.outlineVariant,
    );
  }

  @override
  bool shouldRepaint(_PanelPainter old) =>
      colors != old.colors || edge != old.edge || fraction != old.fraction;
}

Path _panelOutline(
  Rect rect,
  AxisDirection? edge,
  double fraction, {
  double radius = AppDimens.cardRadius,
  double? tipOffset,
}) {
  final body = Path()
    ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
  if (edge == null) return body;
  final length = axisDirectionToAxis(edge) == Axis.horizontal
      ? rect.height
      : rect.width;
  final half = math.min(9.0, length / 2 - radius);
  if (half < 3) return body;
  final margin = radius + half;
  final center = (tipOffset ?? length * fraction).clamp(
    margin,
    length - margin,
  );
  Offset point(double along, double out) => switch (edge) {
    AxisDirection.up => Offset(rect.left + center + along, rect.top - out),
    AxisDirection.down => Offset(rect.left + center + along, rect.bottom + out),
    AxisDirection.left => Offset(rect.left - out, rect.top + center + along),
    AxisDirection.right => Offset(rect.right + out, rect.top + center + along),
  };
  final tip = Path()
    ..addPolygon([point(-half, -1), point(0, 7), point(half, -1)], true);
  return Path.combine(PathOperation.union, body, tip);
}

/// Keep the tip inside the menu's clip, with room reserved by the content padding.
class RailBubbleBorder extends OutlinedBorder {
  const RailBubbleBorder({super.side, this.tipOffset});
  final double? tipOffset;

  @override
  RailBubbleBorder copyWith({BorderSide? side}) =>
      RailBubbleBorder(side: side ?? this.side, tipOffset: tipOffset);

  @override
  ShapeBorder scale(double t) => copyWith(side: side.scale(t));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _panelOutline(
    const EdgeInsets.only(left: 7).deflateRect(rect),
    AxisDirection.left,
    .5,
    radius: tipOffset == null ? 7 : AppDimens.controlRadius,
    tipOffset: tipOffset,
  );

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect.deflate(side.width));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style != BorderStyle.none) {
      canvas.drawPath(
        getOuterPath(rect.deflate(side.width / 2)),
        side.toPaint(),
      );
    }
  }
}

class RailTooltip extends StatelessWidget {
  const RailTooltip({super.key, required this.message, required this.child});
  final String message;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: message,
    constraints: const BoxConstraints(minHeight: 30),
    padding: const EdgeInsets.fromLTRB(17, 6, 10, 6),
    decoration: ShapeDecoration(
      color: Theme.of(context).colorScheme.inverseSurface,
      shape: const RailBubbleBorder(),
    ),
    positionDelegate: (position) => Offset(
      position.target.dx + position.targetSize.width / 2 + 5,
      (position.target.dy - position.tooltipSize.height / 2).clamp(
        0.0,
        math.max(
          0.0,
          position.overlaySize.height - position.tooltipSize.height,
        ),
      ),
    ),
    child: child,
  );
}
