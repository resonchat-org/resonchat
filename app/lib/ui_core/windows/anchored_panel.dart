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

  /// Overrides the default fade-scale reveal with the placement alignment.
  final AnchoredPanelRevealBuilder? revealBuilder;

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
          final left = target.left;
          final right = bounds.width - target.right;
          final above = target.top;
          final below = bounds.height - target.bottom;
          final gapSide = sideGap ?? gap;
          final horizontal =
              preferSide &&
              width != null &&
              math.max(left, right) >= width! + gapSide;
          final space = horizontal
              ? math.max(left, right)
              : math.max(above, below);
          // When a bubble fills the viewport, keep the menu usable without
          // pointing at an obscured or off-screen target.
          final attached =
              space >= 144 && target.overlaps(Offset.zero & bounds);
          final offset = attached
              ? (horizontal ? bounds.width : bounds.height) -
                    space +
                    (horizontal ? gapSide : gap)
              : 0.0;
          final edge = horizontal
              ? (left > right ? AxisDirection.right : AxisDirection.left)
              : (above > below ? AxisDirection.down : AxisDirection.up);
          final padding = switch (edge) {
            AxisDirection.left => EdgeInsets.only(left: offset),
            AxisDirection.right => EdgeInsets.only(right: offset),
            AxisDirection.up => EdgeInsets.only(top: offset),
            AxisDirection.down => EdgeInsets.only(bottom: offset),
          };
          // Using the same fraction on both rectangles keeps their anchor
          // points coincident as the menu changes size.
          final fraction =
              (horizontal
                      ? target.center.dy / bounds.height
                      : target.center.dx / bounds.width)
                  .clamp(0.0, 1.0);
          final along = fraction * 2 - 1;
          final sideAlong = horizontal && alignSideStart ? -1.0 : along;
          final alignment = switch (edge) {
            AxisDirection.left => Alignment(-1, sideAlong),
            AxisDirection.right => Alignment(1, sideAlong),
            AxisDirection.up => Alignment(along, -1),
            AxisDirection.down => Alignment(along, 1),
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
                    child: SizedBox(width: width, child: child),
                  ),
                )
              : SizedBox(width: width, child: child);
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
