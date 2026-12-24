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

class DialogCell extends StatefulWidget {
  const DialogCell({
    super.key,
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
  });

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
        ? scheme.secondaryContainer
        : _hovered
        ? scheme.onSurface.withValues(alpha: 0.06)
        : Colors.transparent;

    final row = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onDoubleTap: widget.onDoubleTap,
        child: AnimatedContainer(
          duration: motionDuration(context, kMotionFast),
          curve: kMotionFastCurve,
          constraints: BoxConstraints(
            minHeight: AppDimens.twoLineHeight(
              context,
              AppDimens.chatsRowHeight,
            ),
          ),
          color: background,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              widget.leading,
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
                                (theme.textTheme.titleMedium ??
                                        const TextStyle())
                                    .copyWith(
                                      fontWeight: widget.titleWeight,
                                      color: widget.selected
                                          ? scheme.onSecondaryContainer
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
        ),
      ),
    );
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
