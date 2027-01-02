// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared MD3 Expressive building blocks used across every screen: tonal
// backdrop, rounded group cards, icon badges, staggered
// entrances and consistent empty states.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';

/// A single form or list can use the desktop window itself as its surface.
class ExpressiveBackdrop extends StatelessWidget {
  const ExpressiveBackdrop({
    super.key,
    required this.child,
    this.standalone = false,
  });

  final Widget child;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final flat = standalone && DesktopWindows.isTaskRoot(context);
    return Material(
      color: flat ? scheme.surfaceBright : scheme.surface,
      child: flat ? _TaskSurface(child: child) : child,
    );
  }
}

class _TaskSurface extends InheritedWidget {
  const _TaskSurface({required super.child});

  @override
  bool updateShouldNotify(_TaskSurface oldWidget) => false;
}

/// Full-screen scaffold body with tonal backdrop and optional floating app bar.
class ExpressiveScaffold extends StatelessWidget {
  const ExpressiveScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.standalone = false,
  });

  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inWindow = DesktopWindows.isTaskRoot(context);
    return Scaffold(
      backgroundColor: scheme.surface,
      body: ExpressiveBackdrop(
        standalone: standalone,
        child: Column(
          children: [
            if (inWindow && leading == null) ...[
              if (actions != null)
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: actions!,
                ),
            ] else
              AppBar(
                title: Text(title),
                actions: actions,
                leading: leading,
                automaticallyImplyLeading: automaticallyImplyLeading,
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                scrolledUnderElevation: 0,
              ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// Filled tonal card for related content.
class ExpressiveCard extends StatelessWidget {
  const ExpressiveCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin = EdgeInsets.zero,
    this.radius = AppDimens.cardRadius,
    this.borderRadius,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double radius;
  final BorderRadius? borderRadius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    if (color == null &&
        context.dependOnInheritedWidgetOfExactType<_TaskSurface>() != null) {
      return Padding(padding: margin, child: content);
    }
    return Padding(
      padding: margin,
      child: Material(
        color: color ?? Theme.of(context).colorScheme.surfaceBright,
        borderRadius: borderRadius ?? BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: content,
      ),
    );
  }
}

/// Rounded group of rows (settings sections, contact shortcuts, profile blocks).
class ExpressiveGroup extends StatelessWidget {
  const ExpressiveGroup({
    super.key,
    required this.children,
    this.margin = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.padding = const EdgeInsets.symmetric(vertical: 4),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ExpressiveCard(
      margin: margin,
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: children,
      ),
    );
  }
}

/// Section caption above a group card.
class ExpressiveSectionLabel extends StatelessWidget {
  const ExpressiveSectionLabel(
    this.title, {
    super.key,
    this.trailing,
    this.icon,
  });

  final String title;
  final Widget? trailing;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: scheme.primary),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Tonal rounded-square leading badge for rows.
class ExpressiveIconBadge extends StatelessWidget {
  const ExpressiveIconBadge({
    super.key,
    required this.icon,
    this.color,
    this.size = 40,
    this.iconSize = 20,
  });

  final IconData icon;
  final Color? color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = color ?? scheme.onSecondaryContainer;
    final fill = color == null
        ? scheme.secondaryContainer
        : Color.alphaBlend(
            ink.withValues(alpha: 0.14),
            scheme.surfaceContainerHigh,
          );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(size * 0.30),
      ),
      child: Icon(icon, size: iconSize, color: ink),
    );
  }
}

/// One-shot fade + rise used to stagger list content on first build.
class ExpressiveEntrance extends StatelessWidget {
  const ExpressiveEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = 14,
  });

  final Widget child;
  final int index;

  /// Kept for source compatibility; the shared-axis transition owns its
  /// standard travel distance.
  final double offset;

  @override
  Widget build(BuildContext context) => MotionEntrance(
    delay: Duration(milliseconds: 45 * index.clamp(0, 5)),
    child: child,
  );
}

/// Friendly empty state with a tonal icon medallion.
class ExpressiveEmptyState extends StatelessWidget {
  const ExpressiveEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.showCard = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// Keep the icon and text readable over a wallpaper.
  final bool showCard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget content = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 88,
          height: 88,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 40, color: scheme.onPrimaryContainer),
        ),
        const SizedBox(height: 18),
        Text(
          title,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge?.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              height: 1.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    if (showCard) {
      // Keep the card square unless wrapped text needs more height.
      const side = 184.0;
      content = ExpressiveCard(
        color: scheme.surfaceContainer,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: side,
            maxWidth: side,
            minHeight: side,
          ),
          child: content,
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.all(showCard ? 16 : 32),
        child: content,
      ),
    );
  }
}

/// Leading widget for an [ExpressiveGroup] row.
class ExpressiveTile extends StatelessWidget {
  const ExpressiveTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconColor,
    this.titleColor,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? iconColor;
  final Color? titleColor;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = danger ? scheme.error : iconColor;
    return ListTile(
      leading: ExpressiveIconBadge(icon: icon, color: color),
      title: Text(
        title,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w500,
          color: danger ? scheme.error : titleColor ?? scheme.onSurface,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.3,
                color: danger
                    ? scheme.error.withValues(alpha: 0.85)
                    : scheme.onSurfaceVariant,
              ),
            ),
      trailing:
          trailing ??
          (onTap == null
              ? null
              : Icon(Icons.chevron_right, color: scheme.onSurfaceVariant)),
      onTap: onTap,
    );
  }
}

/// Short, noninteractive state that remains readable without color.
class StatusLabel extends StatelessWidget {
  const StatusLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
