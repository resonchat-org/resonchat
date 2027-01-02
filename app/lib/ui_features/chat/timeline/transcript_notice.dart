// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/timed_label.dart';

class TranscriptNotice extends StatelessWidget {
  const TranscriptNotice(this.label, {super.key, this.time, this.onView});
  final String label;
  final String? time;
  final VoidCallback? onView;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BubbleColors.message(
      theme.colorScheme,
      mine: false,
      mentionsMe: false,
    );
    final style = theme.textTheme.labelMedium?.copyWith(
      color: colors.bubbleBody,
    );
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: time == null
              ? Text(label, textAlign: TextAlign.center, style: style)
              : TimedLabel(
                  label,
                  time!,
                  style: style,
                  timeColor: colors.bubbleStamp,
                  center: true,
                ),
        ),
        if (onView != null)
          Tooltip(
            message: context.l10n.viewRetractedMessage,
            child: InkResponse(
              onTap: onView,
              radius: 16,
              child: SizedBox.square(
                dimension: 24,
                child: Icon(
                  Icons.visibility_outlined,
                  size: 14,
                  color: colors.bubbleMeta,
                ),
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 3),
      child: Center(
        child: Material(
          color: colors.background,
          // Round one-line notices into pills without cutting into wrapped text.
          borderRadius: BorderRadius.circular(AppDimens.bubbleRadius),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: content,
          ),
        ),
      ),
    );
  }
}
