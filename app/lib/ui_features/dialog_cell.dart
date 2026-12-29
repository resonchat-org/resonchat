// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The list row shared by Chats and Contacts.
//
// A flat, full-bleed Material list item: no per-row card, radius or margin.
// Hierarchy comes from the pane surface behind the list and the row's tonal
// hover/selected state. ChatRow adds unread, time, and swipe on top of it.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

enum DialogCellDensity {
  chat(AppDimens.chatsRowHeight, 6),
  contact(60, 6),
  shortcut(56, 4);

  const DialogCellDensity(this.height, this.padding);
  final double height, padding;
}

class DialogCell extends StatefulWidget {
  const DialogCell({
    super.key,
    this.density = DialogCellDensity.chat,
    required this.leading,
    required this.title,
    this.titleWeight = FontWeight.w500,
    this.titleLeading = const [],
    this.titleTrailing,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.onDoubleTap,
    this.selected = false,
    this.margin = EdgeInsets.zero,
    this.roundedSelection = false,
  });

  final DialogCellDensity density;
  final Widget leading;
  final String title;
  final FontWeight titleWeight;
  final List<Widget> titleLeading;
  final Widget? titleTrailing;

  /// Second line. Omitted, the title sits in the middle of the row.
  final Widget? subtitle;

  /// Icon at the end of the row, outside the title line.
  final Widget? trailing;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;
  final bool selected;

  /// Optional inset; chat/contact lists keep rows full-bleed.
  final EdgeInsetsGeometry margin;

  /// Contact lists use an inset rounded highlight for the selected row.
  final bool roundedSelection;

  @override
  State<DialogCell> createState() => _DialogCellState();
}

class _DialogCellState extends State<DialogCell> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = widget.subtitle;
    final background = widget.selected
        ? scheme.primaryContainer
        : _hovered
        ? scheme.onSurface.withValues(alpha: 0.06)
        : Colors.transparent;

    final content = AnimatedContainer(
      duration: motionDuration(context, kMotionFast),
      curve: kMotionFastCurve,
      constraints: BoxConstraints(
        minHeight: AppDimens.twoLineHeight(context, widget.density.height),
      ),
      color: widget.roundedSelection ? Colors.transparent : background,
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: widget.density.padding,
      ),
      child: Row(
        children: [
          RepaintBoundary(child: widget.leading),
          const SizedBox(width: AppDimens.chatsAvatarGap),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ...widget.titleLeading,
                    Expanded(
                      child: AnimatedDefaultTextStyle(
                        duration: motionDuration(context, kMotionFast),
                        curve: kMotionFastCurve,
                        style:
                            (theme.textTheme.titleMedium ?? const TextStyle())
                                .copyWith(
                                  fontWeight: widget.titleWeight,
                                  color: widget.selected
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
                                ),
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    ?widget.titleTrailing,
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: AppDimens.chatsTitleGap),
                  subtitle,
                ],
              ],
            ),
          ),
          if (widget.trailing != null) ...[
            const SizedBox(width: 8),
            widget.trailing!,
          ],
        ],
      ),
    );
    final ink = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onDoubleTap: widget.onDoubleTap,
        hoverColor: widget.roundedSelection ? Colors.transparent : null,
        highlightColor: widget.roundedSelection ? Colors.transparent : null,
        borderRadius: widget.roundedSelection
            ? BorderRadius.circular(AppDimens.menuRadius)
            : null,
        // Keep static previews out of the ink animation after selection settles.
        child: RepaintBoundary(child: content),
      ),
    );
    final row = widget.roundedSelection
        ? Stack(
            children: [
              Positioned.fill(
                left: 8,
                right: 8,
                top: 4,
                bottom: 4,
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: motionDuration(context, kMotionFast),
                    curve: kMotionFastCurve,
                    decoration: BoxDecoration(
                      color: background,
                      borderRadius: BorderRadius.circular(AppDimens.menuRadius),
                    ),
                  ),
                ),
              ),
              ink,
            ],
          )
        : ink;
    final child = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      child: row,
    );
    if (widget.margin == EdgeInsets.zero) return child;
    return Padding(padding: widget.margin, child: child);
  }
}
