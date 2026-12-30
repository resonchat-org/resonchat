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
    final color = context.appColors.textSecondary;
    final style = TextStyle(
      fontSize: AppDimens.timeFontSize - .5,
      height: 1.4,
      fontWeight: FontWeight.w500,
      color: color,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: time == null
                ? Text(label, textAlign: TextAlign.center, style: style)
                : TimedLabel(label, time!, style: style, center: true),
          ),
          if (onView != null)
            Tooltip(
              message: context.l10n.viewRetractedMessage,
              child: InkResponse(
                onTap: onView,
                radius: 16,
                child: SizedBox.square(
                  dimension: 24,
                  child: Center(
                    child: Icon(
                      Icons.visibility_outlined,
                      size: 14,
                      color: color,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
