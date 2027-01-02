// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

/// Let the timestamp wrap as a unit when the label fills the line.
class TimedLabel extends StatelessWidget {
  const TimedLabel(
    this.label,
    this.time, {
    super.key,
    this.style,
    this.timeColor,
    this.duration,
    this.center = false,
  });

  final String label;
  final String time;
  final TextStyle? style;
  final Color? timeColor;
  final String? duration;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final size =
        style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    final timeStyle = TextStyle(
      fontSize: (size - 1.5).clamp(10.0, AppDimens.timeFontSize + 1),
      fontWeight: FontWeight.normal,
      color:
          timeColor ?? context.appColors.textSecondary.withValues(alpha: .85),
    );
    return Wrap(
      alignment: center ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      children: [
        Text(label, style: style, textAlign: center ? TextAlign.center : null),
        if (duration != null) Text(duration!, style: timeStyle),
        Text(time, style: timeStyle),
      ],
    );
  }
}
