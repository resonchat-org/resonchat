// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';

/// The search stream is newest first. A day opens at its oldest visible hit.
class HistoryCalendar extends StatefulWidget {
  const HistoryCalendar(this.rows, this.open, {super.key});
  final List<MessageMatch> rows;
  final ValueChanged<MessageMatch> open;
  @override
  State<HistoryCalendar> createState() => _HistoryCalendarState();
}

class _HistoryCalendarState extends State<HistoryCalendar> {
  DateTime? selected;
  @override
  Widget build(BuildContext context) {
    if (widget.rows.isEmpty) {
      return Center(child: Text(context.l10n.noMessagesFound));
    }
    final l = MaterialLocalizations.of(context);
    final months = <DateTime, Map<int, List<MessageMatch>>>{};
    for (final row in widget.rows) {
      final d = row.timestamp.toLocal();
      ((months[DateTime(d.year, d.month)] ??= {})[d.day] ??= []).add(row);
    }
    final month = months.containsKey(selected) ? selected! : months.keys.first;
    final days = months[month]!;
    final offset = DateUtils.firstDayOffset(month.year, month.month, l);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(context.l10n.calendarHint, textAlign: TextAlign.center),
        Center(
          child: OptionButton<DateTime>(
            title: context.l10n.calendarHint,
            options: months.keys,
            current: month,
            label: l.formatMonthYear,
            onSelected: (v) => setState(() => selected = v),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l.formatMonthYear(month)),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
          ),
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 550),
            child: GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 7,
              mainAxisExtent: 66,
              children: [
                for (int i = 0; i < 7; i++)
                  Center(
                    child: Text(
                      l.narrowWeekdays[(l.firstDayOfWeekIndex + i) % 7],
                    ),
                  ),
                for (int i = 0; i < offset; i++) const SizedBox.shrink(),
                for (
                  int d = 1;
                  d <= DateUtils.getDaysInMonth(month.year, month.month);
                  d++
                )
                  TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: days[d] == null
                        ? null
                        : () => widget.open(days[d]!.last),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('$d'),
                        if (days[d] != null)
                          Badge(label: Text('${days[d]!.length}')),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
