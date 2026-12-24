// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared Telegram Desktop / Nagram-style context menu surface.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/anchored_panel.dart';

/// Standard Material fade-scale transition used by menus and anchored panels.
const menuRevealDuration = Duration(milliseconds: 150);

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

/// Nagram-style tonal menu card: 12 dp corners, 8 dp inner inset, shadow only.
class AppMenuCard extends StatelessWidget {
  const AppMenuCard({
    super.key,
    required this.child,
    this.width,
    this.padding = const EdgeInsets.all(8),
  });

  final Widget child;
  final double? width;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 8,
      color: scheme.surfaceContainerHigh,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimens.menuRadius),
      ),
      child: SizedBox(
        width: width,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Nagram separates menu groups with an 8 dp tonal band rather than a hairline.
class AppMenuDivider extends StatelessWidget {
  const AppMenuDivider({super.key});

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 8,
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
    ),
  );
}

class AppMenuRow<T> extends StatelessWidget {
  const AppMenuRow({
    super.key,
    required this.entry,
    required this.onSelected,
    this.first = false,
    this.last = false,
  });

  final AppMenuEntry<T> entry;
  final ValueChanged<T>? onSelected;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = entry.danger ? scheme.error : scheme.onSurface;
    final iconColor = entry.danger ? scheme.error : scheme.onSurfaceVariant;
    final radius = BorderRadius.vertical(
      top: Radius.circular(first ? AppDimens.menuRadius : 0),
      bottom: Radius.circular(last ? AppDimens.menuRadius : 0),
    );
    final selector = entry.danger
        ? scheme.error.withValues(alpha: 0.12)
        : scheme.onSurface.withValues(alpha: 0.10);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        hoverColor: selector,
        splashColor: selector,
        highlightColor: selector,
        onTap: onSelected == null ? null : () => onSelected!(entry.value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppDimens.actionMenuRowHeight,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                if (entry.icon != null) ...[
                  Icon(entry.icon, size: 24, color: iconColor),
                  const SizedBox(width: 19),
                ],
                Expanded(
                  child: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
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
  });

  final List<AppMenuEntry<T>> entries;
  final ValueChanged<T>? onSelected;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < entries.length; i++) ...[
        if (entries[i].dividerBefore) const AppMenuDivider(),
        AppMenuRow<T>(
          entry: entries[i],
          onSelected: onSelected,
          first: i == 0,
          last: i == entries.length - 1,
        ),
      ],
    ],
  );
}

/// Shows a rounded context menu anchored at an overlay-local [anchor].
Future<T?> showAppContextMenu<T>(
  BuildContext context, {
  required Rect anchor,
  required List<AppMenuEntry<T>> entries,
  double width = AppDimens.actionMenuWidth,
  String? semanticLabel,
}) {
  if (entries.isEmpty) return Future<T?>.value();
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
    transitionDuration: motionDuration(context, menuRevealDuration),
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (dialogContext, animation, _) => themes.wrap(
      Builder(
        builder: (context) => AnchoredPanel(
          anchor: anchor,
          animation: animation,
          showTip: false,
          card: false,
          gap: 6,
          child: AppMenuCard(
            width: width,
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
  );
}

/// Convenience wrapper for pointer-triggered context menus.
Future<T?> showAppContextMenuAt<T>(
  BuildContext context, {
  required Offset globalPosition,
  required List<AppMenuEntry<T>> entries,
  double width = AppDimens.actionMenuWidth,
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
