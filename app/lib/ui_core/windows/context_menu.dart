// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared Telegram Desktop / Nagram-style context menu surface.

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';
import 'package:resonchat/ui_core/windows/glass_surface.dart';

/// Standard Material fade-scale transition used by menus and anchored panels.
const menuRevealDuration = Duration(milliseconds: 150);

/// Platform-specific menu metrics: Nagram on mobile, Telegram Desktop on desktop.
class AppMenuMetrics {
  const AppMenuMetrics._({
    required this.desktop,
    required this.radius,
    required this.cardPadding,
    required this.rowMinHeight,
    required this.rowPadding,
    required this.iconSize,
    required this.iconGap,
    required this.fontSize,
    required this.roundRows,
    required this.reactionHeight,
    required this.reactionSlot,
    required this.reactionEmoji,
    required this.reactionPadding,
  });

  static AppMenuMetrics of(BuildContext context) =>
      AppLayout.of(context) == AppLayout.desktop
      ? desktopMetrics
      : mobileMetrics;

  // Telegram Desktop `popupMenuWithIcons`: 8 px radius, 13 px text, 34 px rows.
  static const desktopMetrics = AppMenuMetrics._(
    desktop: true,
    radius: 8,
    cardPadding: EdgeInsets.symmetric(vertical: 5),
    rowMinHeight: 34,
    rowPadding: EdgeInsets.fromLTRB(15, 0, 17, 0),
    iconSize: 24,
    iconGap: 15,
    fontSize: 13,
    roundRows: false,
    reactionHeight: 40,
    reactionSlot: 32,
    reactionEmoji: 24,
    reactionPadding: 6,
  );

  // Nagram `ActionBarMenuSubItem`: 12 dp radius, 16 sp text, 48 dp rows.
  static const mobileMetrics = AppMenuMetrics._(
    desktop: false,
    radius: 12,
    cardPadding: EdgeInsets.all(8),
    rowMinHeight: 48,
    rowPadding: EdgeInsets.symmetric(horizontal: 18),
    iconSize: 24,
    iconGap: 19,
    fontSize: 16,
    roundRows: true,
    reactionHeight: 48,
    reactionSlot: 36,
    reactionEmoji: 30,
    reactionPadding: 8,
  );

  final bool desktop;
  final double radius;
  final EdgeInsets cardPadding;
  final double rowMinHeight;
  final EdgeInsets rowPadding;
  final double iconSize;
  final double iconGap;
  final double fontSize;
  final bool roundRows;
  final double reactionHeight;
  final double reactionSlot;
  final double reactionEmoji;
  final double reactionPadding;

  TextStyle textStyle(BuildContext context) =>
      (Theme.of(context).textTheme.bodyLarge ?? const TextStyle()).copyWith(
        fontSize: fontSize,
        fontWeight: FontWeight.w400,
        height: desktop ? 1.25 : null,
      );

  /// Telegram Desktop measures `clamp(54 + text + 17, 156, 300)`;
  /// Nagram keeps its 216 dp popup width.
  double widthFor(BuildContext context, Iterable<String> labels) {
    if (!desktop) return AppDimens.actionMenuWidth;
    final style = textStyle(context);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    var widest = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textScaler: scaler,
        textDirection: direction,
        maxLines: 1,
      )..layout();
      if (painter.width > widest) widest = painter.width;
      painter.dispose();
    }
    return (widest + 54 + 17).clamp(156.0, 300.0);
  }
}

class AppMenuEntry<T> {
  const AppMenuEntry({
    required this.value,
    required this.label,
    this.icon,
    this.danger = false,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool danger;
  final bool dividerBefore;
}

/// Frosted tonal menu card: Nagram's glass on mobile, Telegram Desktop's
/// 8 px card on desktop. Both are blurred and translucent over the chat.
class AppMenuCard extends StatelessWidget {
  const AppMenuCard({super.key, required this.child, this.width, this.padding});

  final Widget child;
  final double? width;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final metrics = AppMenuMetrics.of(context);
    final radius = metrics.radius;
    final corners = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: [
          BoxShadow(
            color: dark
                ? Colors.transparent
                : Colors.black.withValues(alpha: 0x38 / 255),
            blurRadius: 6,
          ),
        ],
      ),
      child: Material(
        elevation: 0,
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: corners),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: kGlassBlurSigma,
            sigmaY: kGlassBlurSigma,
          ),
          child: CustomPaint(
            foregroundPainter: dark ? null : nagramMenuRim(radius),
            child: ColoredBox(
              color: scheme.surfaceContainerHigh.withValues(
                alpha: dark ? 0.85 : 0.825,
              ),
              child: SizedBox(
                width: width,
                child: Padding(
                  padding: padding ?? metrics.cardPadding,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nagram separates groups with an 8 dp band; Telegram Desktop uses a 1 px line.
class AppMenuDivider extends StatelessWidget {
  const AppMenuDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics = AppMenuMetrics.of(context);
    if (metrics.desktop) {
      return SizedBox(
        height: 11,
        child: Center(
          child: Container(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
      );
    }
    return SizedBox(
      height: 8,
      child: ColoredBox(color: scheme.surfaceContainerHighest),
    );
  }
}

class AppMenuRow<T> extends StatelessWidget {
  const AppMenuRow({
    super.key,
    required this.entry,
    required this.onSelected,
    this.first = false,
    this.last = false,
    this.selected = false,
  });

  final AppMenuEntry<T> entry;
  final ValueChanged<T>? onSelected;
  final bool first;
  final bool last;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics = AppMenuMetrics.of(context);
    final color = entry.danger ? scheme.error : scheme.onSurface;
    final iconColor = entry.danger ? scheme.error : scheme.onSurfaceVariant;
    final radius = !metrics.roundRows
        ? BorderRadius.zero
        : BorderRadius.vertical(
            top: Radius.circular(first ? metrics.radius : 0),
            bottom: Radius.circular(last ? metrics.radius : 0),
          );
    final selector = entry.danger
        ? scheme.error.withValues(alpha: 0.12)
        : scheme.onSurface.withValues(alpha: 0.10);
    final icon = SizedBox(
      width: metrics.iconSize,
      height: metrics.iconSize,
      child: entry.icon == null
          ? null
          : Icon(entry.icon, size: metrics.iconSize, color: iconColor),
    );
    final label = Expanded(
      child: Text(
        entry.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: metrics.textStyle(context).copyWith(color: color),
      ),
    );
    final content = metrics.desktop
        ? Padding(
            padding: metrics.rowPadding,
            child: Row(children: [icon, const SizedBox(width: 15), label]),
          )
        : Padding(
            padding: metrics.rowPadding,
            child: Row(
              children: [
                if (entry.icon != null) ...[
                  icon,
                  SizedBox(width: metrics.iconGap),
                ],
                label,
              ],
            ),
          );
    return Material(
      color: Colors.transparent,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? selector : Colors.transparent,
          borderRadius: radius,
        ),
        child: InkWell(
          borderRadius: radius,
          hoverColor: selected ? Colors.transparent : selector,
          splashColor: selector,
          highlightColor: selected ? Colors.transparent : selector,
          onTap: onSelected == null ? null : () => onSelected!(entry.value),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: metrics.rowMinHeight),
            child: metrics.desktop
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: content,
                  )
                : content,
          ),
        ),
      ),
    );
  }
}

class AppMenuList<T> extends StatelessWidget {
  const AppMenuList({
    super.key,
    required this.entries,
    required this.onSelected,
    this.selectedIndex,
    this.reveal,
  });

  final List<AppMenuEntry<T>> entries;
  final ValueChanged<T>? onSelected;
  final int? selectedIndex;

  /// Nagram item cascade driver (0..1) for the message menu.
  final Animation<double>? reveal;

  static double _cascade(double t, int index, int count) {
    if (count <= 0) return t;
    final waveDuration = 1 / count * math.min(4, count);
    final waveOffset = index / count * (1 - waveDuration);
    return ((t - waveOffset) / waveDuration).clamp(0.0, 1.0);
  }

  Widget _column(BuildContext context, double? t) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < entries.length; i++) ...[
          if (entries[i].dividerBefore) const AppMenuDivider(),
          if (t == null)
            AppMenuRow<T>(
              entry: entries[i],
              onSelected: onSelected,
              first: i == 0,
              last: i == entries.length - 1,
              selected: selectedIndex == i,
            )
          else
            Builder(
              builder: (_) {
                final curve = Curves.easeInOut.transform(t);
                final at = _cascade(curve, i, entries.length);
                return Opacity(
                  opacity: at,
                  child: Transform.translate(
                    offset: Offset(0, -6 * (1 - at)),
                    child: AppMenuRow<T>(
                      entry: entries[i],
                      onSelected: onSelected,
                      first: i == 0,
                      last: i == entries.length - 1,
                      selected: selectedIndex == i,
                    ),
                  ),
                );
              },
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final animation = reveal;
    if (animation == null) return _column(context, null);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) => _column(context, animation.value),
    );
  }
}

double _menuEaseOutCirc(double t) {
  final x = t.clamp(0.0, 1.0);
  return math.sqrt(1 - (x - 1) * (x - 1));
}

/// PanelAnimation for Telegram Desktop menus, Nagram scaleY/cascade on mobile.
class PanelMenuReveal extends StatelessWidget {
  const PanelMenuReveal({
    super.key,
    required this.animation,
    required this.desktop,
    required this.alignment,
    required this.child,
  });

  final Animation<double> animation;
  final bool desktop;
  final Alignment alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = animation.value.clamp(0.0, 1.0);
        if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
          return child!;
        }
        final reverse = animation.status == AnimationStatus.reverse;
        if (desktop) {
          if (reverse) return Opacity(opacity: t, child: child);
          final alpha = _menuEaseOutCirc((t / 0.3).clamp(0.0, 1.0));
          final w = _menuEaseOutCirc((t / 0.6).clamp(0.0, 1.0));
          final h = _menuEaseOutCirc((t / 0.9).clamp(0.0, 1.0));
          return Opacity(
            opacity: alpha,
            child: Transform.scale(
              scaleX: 0.5 + 0.5 * w,
              scaleY: 0.3 + 0.7 * h,
              alignment: alignment,
              child: child,
            ),
          );
        }
        if (reverse) {
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, -5 * (1 - t)),
              child: child,
            ),
          );
        }
        final curve = Curves.easeInOut.transform(t);
        return Opacity(
          opacity: curve,
          child: Transform.scale(
            scaleY: curve,
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    );
  }
}

/// Shows a rounded context menu anchored at an overlay-local [anchor].
Future<T?> showAppContextMenu<T>(
  BuildContext context, {
  required Rect anchor,
  required List<AppMenuEntry<T>> entries,
  double? width,
  String? semanticLabel,
}) {
  if (entries.isEmpty) return Future<T?>.value();
  final desktop = AppLayout.of(context) == AppLayout.desktop;
  final menuWidth =
      width ??
      AppMenuMetrics.of(context)
          .widthFor(context, entries.map((entry) => entry.label));
  final transition = desktop
      ? menuRevealDuration
      : Duration(milliseconds: 150 + 16 * entries.length);
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context).context,
  );
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierColor: Colors.transparent,
    barrierLabel:
        semanticLabel ??
        MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: motionDuration(context, transition),
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (dialogContext, animation, _) => themes.wrap(
      Builder(
        builder: (context) {
          final screen = MediaQuery.sizeOf(context);
          final alignment = Alignment(
            anchor.center.dx > screen.width / 2 ? 1 : -1,
            anchor.center.dy > screen.height / 2 ? 1 : -1,
          );
          return AnchoredPanel(
            anchor: anchor,
            animation: kAlwaysCompleteAnimation,
            showTip: false,
            card: false,
            gap: 6,
            child: PanelMenuReveal(
              animation: animation,
              desktop: desktop,
              alignment: alignment,
              child: AppMenuCard(
                width: menuWidth,
                child: SingleChildScrollView(
                  primary: false,
                  child: AppMenuList<T>(
                    entries: entries,
                    reveal: desktop ? null : animation,
                    onSelected: (value) =>
                        Navigator.of(dialogContext).pop(value),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

/// Convenience wrapper for pointer-triggered context menus.
Future<T?> showAppContextMenuAt<T>(
  BuildContext context, {
  required Offset globalPosition,
  required List<AppMenuEntry<T>> entries,
  double? width,
  String? semanticLabel,
}) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final point = overlay?.globalToLocal(globalPosition) ?? globalPosition;
  return showAppContextMenu<T>(
    context,
    anchor: Rect.fromLTWH(point.dx, point.dy, 0, 0),
    entries: entries,
    width: width,
    semanticLabel: semanticLabel,
  );
}
