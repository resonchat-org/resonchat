// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The list row shared by Chats and Contacts.
//
// Telegram draws this as DialogCell: a two-line row, the chat-list
// avatar, a title, and an optional second line. ChatRow adds unread, time,
// and swipe on top of it. Contacts fill the same row with last seen and JID.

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
    this.margin = const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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

  /// Inset around the rounded row surface.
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
        ? scheme.surfaceContainerLow
        : scheme.surfaceBright;

    final radius = BorderRadius.circular(AppDimens.cardRadius);
    return Padding(
      padding: widget.margin,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: widget.onTap == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onDoubleTap: widget.onDoubleTap,
            child: AnimatedContainer(
              duration: motionDuration(context, kMotionFast),
              curve: kMotionFastCurve,
              constraints: BoxConstraints(
                minHeight:
                    AppDimens.twoLineHeight(context, AppDimens.chatsRowHeight) -
                    4,
              ),
              decoration: BoxDecoration(
                color: background,
                borderRadius: radius,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
        ),
      ),
    );
  }
}
