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

/// Nagram mobile popup open duration. Keep every entry in one quick reveal so
/// long action lists do not feel slower than short ones.
const menuRevealDuration = Duration(milliseconds: 150);
const mobileMenuShowDuration = menuRevealDuration;

/// Telegram Desktop `defaultPopupMenu` durations.
const desktopMenuShowDuration = Duration(milliseconds: 200);
const desktopMenuHideDuration = Duration(milliseconds: 150);

/// Nagram `ChatActivity` long-press menu dismiss duration.
const mobileMenuDismissDuration = Duration(milliseconds: 220);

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

  // Telegram Desktop `popupMenuWithIcons`: 8 px radius, 13 px text, compact rows.
  static const desktopMetrics = AppMenuMetrics._(
    desktop: true,
    radius: 8,
    cardPadding: EdgeInsets.symmetric(vertical: 5),
    rowMinHeight: 32,
    rowPadding: EdgeInsets.fromLTRB(17, 0, 17, 0),
    iconSize: 24,
    iconGap: 15,
    fontSize: 13,
    roundRows: false,
    reactionHeight: 40,
    reactionSlot: 32,
    reactionEmoji: 26,
    reactionPadding: 7,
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
    reactionEmoji: 34,
    reactionPadding: 8,
  );

  static const desktopShadow = BoxShadow(
    color: Color.fromRGBO(0, 0, 0, 0.25),
    blurRadius: 5,
    offset: Offset(0, 1),
  );
  static const _mobileShadow = BoxShadow(
    color: Color(0x38000000),
    blurRadius: 6,
  );

  BoxShadow get cardShadow => desktop ? desktopShadow : _mobileShadow;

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
  /// the message menu keeps Nagram's 216 dp card width.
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

  /// Nagram's `SimpleActionBarMenuOverlay` menu: rows go edge to edge inside
  /// a 196 dp minimum pill, growing only for longer labels.
  double overlayWidthFor(BuildContext context, Iterable<String> labels) {
    if (desktop) return widthFor(context, labels);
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
    final required = rowPadding.horizontal + iconSize + iconGap + widest;
    final maxWidth = math.max(120.0, MediaQuery.sizeOf(context).width - 16);
    final minWidth = math.min(196.0, maxWidth);
    return required.clamp(minWidth, maxWidth);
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
  const AppMenuCard({
    super.key,
    required this.child,
    this.width,
    this.padding,
    this.shadow,
    this.overlay = false,
    this.cornerRadius,
    this.surfaceColor,
  });

  final Widget child;
  final double? width;
  final EdgeInsetsGeometry? padding;
  final double? cornerRadius;
  final Color? surfaceColor;

  /// When set, overrides the default shadow behavior.
  final bool? shadow;

  /// Mobile header/list overflow opens in Nagram's overlay style.
  final bool overlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final metrics = AppMenuMetrics.of(context);
    final overlayMobile = overlay && !metrics.desktop;
    final radius = cornerRadius ?? (overlayMobile ? 22.0 : metrics.radius);
    final corners = BorderRadius.circular(radius);
    final desktop = metrics.desktop;
    final card = Material(
      elevation: 0,
      color: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: corners),
      child: desktop
          ? DecoratedBox(
              decoration: ShapeDecoration(
                color: surfaceColor ?? theme.colorScheme.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                  borderRadius: corners,
                  side: BorderSide(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.65,
                    ),
                    width: 0.7,
                  ),
                ),
              ),
              child: SizedBox(
                width: width,
                child: Padding(
                  padding: padding ?? metrics.cardPadding,
                  child: child,
                ),
              ),
            )
          : BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: kGlassMenuBlurSigma,
                sigmaY: kGlassMenuBlurSigma,
              ),
              child: CustomPaint(
                foregroundPainter: dark ? null : nagramMenuRim(radius),
                child: ColoredBox(
                  color: surfaceColor ?? menuSurfaceColor(context),
                  child: SizedBox(
                    width: width,
                    child: Padding(
                      padding:
                          padding ??
                          (overlayMobile
                              ? const EdgeInsets.symmetric(vertical: 5)
                              : metrics.cardPadding),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
    );
    if (dark || !(shadow ?? !metrics.desktop)) return card;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: [metrics.cardShadow],
      ),
      child: card,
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
        height: 9,
        child: Center(
          child: Container(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.55),
          ),
        ),
      );
    }
    return SizedBox(
      height: 6,
      child: Center(
        child: Container(
          height: 0.7,
          margin: const EdgeInsets.symmetric(horizontal: 18),
          color: scheme.outlineVariant.withValues(alpha: 0.32),
        ),
      ),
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
        ? scheme.error.withValues(alpha: metrics.desktop ? 0.10 : 0.12)
        : scheme.onSurface.withValues(alpha: metrics.desktop ? 0.06 : 0.10);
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
            child: Row(
              children: [
                icon,
                SizedBox(width: metrics.iconGap),
                label,
              ],
            ),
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
            child: content,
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
              first: i == 0 || entries[i].dividerBefore,
              last:
                  i == entries.length - 1 ||
                  (i + 1 < entries.length && entries[i + 1].dividerBefore),
              selected: selectedIndex == i,
            )
          else
            Builder(
              builder: (_) {
                final curve = androidAccelerateDecelerate(t);
                final at = _cascade(curve, i, entries.length);
                return Opacity(
                  opacity: at,
                  child: Transform.translate(
                    offset: Offset(0, -6 * (1 - at)),
                    child: AppMenuRow<T>(
                      entry: entries[i],
                      onSelected: onSelected,
                      first: i == 0 || entries[i].dividerBefore,
                      last:
                          i == entries.length - 1 ||
                          (i + 1 < entries.length &&
                              entries[i + 1].dividerBefore),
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
      builder: (context, _) => _column(
        context,
        animation.status == AnimationStatus.reverse ? 1.0 : animation.value,
      ),
    );
  }
}

double _menuEaseOutCirc(double t) {
  final x = t.clamp(0.0, 1.0);
  return math.sqrt(1 - (x - 1) * (x - 1));
}

/// Android `AccelerateDecelerateInterpolator`.
double androidAccelerateDecelerate(double t) =>
    math.cos((t + 1) * math.pi) / 2 + 0.5;

/// Android `OvershootInterpolator(tension)`.
double androidOvershoot(double t, double tension) {
  final x = t - 1;
  return x * x * ((tension + 1) * x + tension) + 1;
}

/// PanelAnimation for Telegram Desktop menus, Nagram scaleY/cascade on mobile.
class PanelMenuReveal extends StatelessWidget {
  const PanelMenuReveal({
    super.key,
    required this.animation,
    required this.desktop,
    required this.alignment,
    required this.child,
    this.shadow = true,
  });

  final Animation<double> animation;
  final bool desktop;
  final Alignment alignment;
  final Widget child;

  /// Whether to paint the desktop frame shadow around the animated panel.
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = animation.value.clamp(0.0, 1.0);
        final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
        final reverse = animation.status == AnimationStatus.reverse;
        if (desktop) {
          return _DesktopPanelReveal(
            animation: reduced ? 1 : t,
            reverse: !reduced && reverse,
            origin: alignment,
            menuBackground: menuSurfaceColor(context),
            shadow: shadow,
            child: child!,
          );
        }
        if (reduced) return child!;
        if (reverse) {
          final curved = androidAccelerateDecelerate(1 - t);
          return Opacity(
            opacity: 1 - curved,
            child: Transform.translate(
              offset: Offset(0, -5 * curved),
              child: child,
            ),
          );
        }
        final curve = androidAccelerateDecelerate(t);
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

Color menuSurfaceColor(BuildContext context) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  return theme.colorScheme.surfaceContainerHigh.withValues(
    alpha: dark ? 0.85 : 0.825,
  );
}

class _DesktopPanelReveal extends StatelessWidget {
  const _DesktopPanelReveal({
    required this.animation,
    required this.reverse,
    required this.origin,
    required this.menuBackground,
    required this.shadow,
    required this.child,
  });

  final double animation;
  final bool reverse;
  final Alignment origin;
  final Color menuBackground;
  final bool shadow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = AppMenuMetrics.desktopMetrics.radius;
    final t = reverse ? 1.0 : animation;
    final alpha = reverse
        ? animation
        : _menuEaseOutCirc((t / 0.3).clamp(0.0, 1.0));
    final widthProgress = _menuEaseOutCirc((t / 0.6).clamp(0.0, 1.0));
    final heightProgress = _menuEaseOutCirc((t / 0.9).clamp(0.0, 1.0));
    final fade = _menuEaseOutCirc(t);
    final widthFactor = 0.5 + 0.5 * widthProgress;
    final heightFactor = 0.3 + 0.7 * heightProgress;
    final settled = t >= 0.9;
    return Opacity(
      opacity: alpha,
      child: CustomPaint(
        painter: shadow
            ? GlassShapeShadowPainter(
                shadow: AppMenuMetrics.desktopShadow,
                pathBuilder: (size) => Path()
                  ..addRRect(
                    RRect.fromRectAndRadius(
                      _originRect(size, origin, widthFactor, heightFactor),
                      Radius.circular(radius),
                    ),
                  ),
              )
            : null,
        foregroundPainter: settled
            ? null
            : _DesktopPanelFadePainter(
                origin: origin,
                widthFactor: widthFactor,
                heightFactor: heightFactor,
                fade: fade,
                background: menuBackground,
              ),
        // Keep the same element tree so focus and scroll state survive reveal.
        child: ClipRect(
          clipBehavior: settled ? Clip.none : Clip.hardEdge,
          clipper: settled
              ? null
              : _OriginRectClipper(
                  origin: origin,
                  widthFactor: widthFactor,
                  heightFactor: heightFactor,
                ),
          child: child,
        ),
      ),
    );
  }
}

Rect _originRect(
  Size size,
  Alignment origin,
  double widthFactor,
  double heightFactor,
) {
  final width = size.width * widthFactor;
  final height = size.height * heightFactor;
  final dx = origin.x <= -0.99
      ? 0.0
      : origin.x >= 0.99
      ? size.width - width
      : (size.width - width) * (origin.x + 1) / 2;
  final dy = origin.y <= -0.99
      ? 0.0
      : origin.y >= 0.99
      ? size.height - height
      : (size.height - height) * (origin.y + 1) / 2;
  return Rect.fromLTWH(dx, dy, width, height);
}

class _OriginRectClipper extends CustomClipper<Rect> {
  const _OriginRectClipper({
    required this.origin,
    required this.widthFactor,
    required this.heightFactor,
  });

  final Alignment origin;
  final double widthFactor;
  final double heightFactor;

  @override
  Rect getClip(Size size) =>
      _originRect(size, origin, widthFactor, heightFactor);

  @override
  bool shouldReclip(_OriginRectClipper oldClipper) =>
      oldClipper.origin != origin ||
      oldClipper.widthFactor != widthFactor ||
      oldClipper.heightFactor != heightFactor;
}

/// TG Desktop `PanelAnimation` 20% fade mask into the menu background.
class _DesktopPanelFadePainter extends CustomPainter {
  const _DesktopPanelFadePainter({
    required this.origin,
    required this.widthFactor,
    required this.heightFactor,
    required this.fade,
    required this.background,
  });

  final Alignment origin;
  final double widthFactor;
  final double heightFactor;
  final double fade;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = _originRect(size, origin, widthFactor, heightFactor);
    if (frame.isEmpty) return;
    final frameHeight = frame.height;
    final oldTop = (fade * size.height).clamp(0.0, frameHeight);
    final fadeHeight = size.height * 0.2;
    final oldBottom = oldTop < frameHeight
        ? math.min(oldTop + fadeHeight, frameHeight)
        : frameHeight;
    if (oldTop >= oldBottom) return;
    final bottomOrigin = origin.y > 0;
    final top = bottomOrigin ? size.height - oldBottom : oldTop;
    final bottom = bottomOrigin ? size.height - oldTop : oldBottom;
    final gradientRect = Rect.fromLTRB(0, top, size.width, bottom);
    final colors = bottomOrigin
        ? [background, background.withValues(alpha: 0)]
        : [background.withValues(alpha: 0), background];
    canvas.save();
    canvas.clipRect(frame);
    canvas.drawRect(
      gradientRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ).createShader(gradientRect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DesktopPanelFadePainter oldDelegate) =>
      oldDelegate.origin != origin ||
      oldDelegate.widthFactor != widthFactor ||
      oldDelegate.heightFactor != heightFactor ||
      oldDelegate.fade != fade ||
      oldDelegate.background != background;
}

class _MenuDialogRoute<T> extends RawDialogRoute<T> {
  _MenuDialogRoute({
    required super.pageBuilder,
    required this.reverseDuration,
    super.barrierDismissible,
    super.barrierColor,
    super.barrierLabel,
    super.transitionDuration,
    super.transitionBuilder,
    super.settings,
  });

  final Duration reverseDuration;

  @override
  Duration get reverseTransitionDuration => reverseDuration;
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
          .overlayWidthFor(context, entries.map((entry) => entry.label));
  final forward = desktop ? desktopMenuShowDuration : mobileMenuShowDuration;
  final reverse = desktop ? desktopMenuHideDuration : menuRevealDuration;
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context).context,
  );
  return Navigator.of(context, rootNavigator: false).push<T>(
    _MenuDialogRoute<T>(
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel:
          semanticLabel ??
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: motionDuration(context, forward),
      reverseDuration: motionDuration(context, reverse),
      transitionBuilder: (_, _, _, child) => child,
      pageBuilder: (dialogContext, animation, _) => themes.wrap(
        Builder(
          builder: (context) => AnchoredPanel(
            anchor: anchor,
            animation: kAlwaysCompleteAnimation,
            showTip: false,
            card: false,
            gap: 6,
            revealBuilder: (context, placement, child) => PanelMenuReveal(
              animation: animation,
              desktop: desktop,
              alignment: placement,
              child: child,
            ),
            child: AppMenuCard(
              width: menuWidth,
              overlay: true,
              child: SingleChildScrollView(
                primary: false,
                child: AppMenuList<T>(
                  entries: entries,
                  onSelected: (value) => Navigator.of(dialogContext).pop(value),
                ),
              ),
            ),
          ),
        ),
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
