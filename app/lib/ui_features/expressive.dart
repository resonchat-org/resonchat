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

/// Flat expressive page surface. Earlier tonal gradients/blobs were too busy;
/// keep the canvas quiet so cards and content carry the hierarchy.
class ExpressiveBackdrop extends StatelessWidget {
  const ExpressiveBackdrop({super.key, required this.child, this.blur = true});

  final Widget child;

  /// Kept for source compatibility; no decorative blur is drawn.
  final bool blur;

  @override
  Widget build(BuildContext context) {
    return Material(color: Theme.of(context).colorScheme.surface, child: child);
  }
}

/// Full-screen scaffold body with tonal backdrop and optional floating app bar.
class ExpressiveScaffold extends StatelessWidget {
  const ExpressiveScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions,
    this.leading,
    this.floatingActionButton,
  });

  final String title;
  final Widget body;
  final List<Widget>? actions;
  final Widget? leading;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inWindow = DesktopWindows.isTaskRoot(context);
    return Scaffold(
      backgroundColor: scheme.surface,
      floatingActionButton: floatingActionButton,
      body: ExpressiveBackdrop(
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
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double radius;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: margin,
      child: Material(
        color: color ?? scheme.surfaceBright,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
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
class ExpressiveEntrance extends StatefulWidget {
  const ExpressiveEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = 14,
  });

  final Widget child;
  final int index;
  final double offset;

  @override
  State<ExpressiveEntrance> createState() => _ExpressiveEntranceState();
}

class _ExpressiveEntranceState extends State<ExpressiveEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration:
        Md3Motion.defaultSpatialDuration +
        Duration(milliseconds: 45 * widget.index.clamp(0, 5)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      if (!_controller.isCompleted) _controller.value = 1;
    } else if (_controller.isDismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final v = _controller.value;
        final fade = Md3Motion.defaultEffects.transform(v).clamp(0.0, 1.0);
        final move = Md3Motion.defaultSpatial.transform(v);
        return Opacity(
          opacity: fade,
          child: Transform.translate(
            offset: Offset(0, widget.offset * (1 - move)),
            child: child,
          ),
        );
      },
    );
  }
}

/// Friendly empty state with a tonal icon medallion.
class ExpressiveEmptyState extends StatelessWidget {
  const ExpressiveEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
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
        ),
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
