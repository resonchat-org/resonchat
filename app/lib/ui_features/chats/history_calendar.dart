// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';

/// Calendar dates are local midnights. Use calendar arithmetic across DST.
String historyDateLabel(BuildContext context, Set<DateTime> days) {
  if (days.isEmpty) return context.l10n.filterDate;
  final format = MaterialLocalizations.of(context).formatCompactDate;
  final sorted = days.toList()..sort();
  final labels = <String>[];
  var start = sorted.first;
  var end = start;
  String label() =>
      start == end ? format(start) : '${format(start)} – ${format(end)}';
  for (final day in sorted.skip(1)) {
    if (DateUtils.addDaysToDate(end, 1) != day) {
      labels.add(label());
      start = day;
    }
    end = day;
  }
  labels.add(label());
  final summary = labels.join(', ');
  return summary.length <= 23
      ? summary
      : context.l10n.calendarDays(days.length);
}

/// Counts always describe the other filters, so selecting a day leaves other
/// matching days available. The dialog owns the draft selection.
class HistoryCalendar extends StatefulWidget {
  const HistoryCalendar({
    super.key,
    required this.counts,
    required this.selected,
    required this.onChanged,
  });

  final Map<DateTime, int> counts;
  final Set<DateTime> selected;
  final ValueChanged<Set<DateTime>> onChanged;

  @override
  State<HistoryCalendar> createState() => _HistoryCalendarState();
}

class _HistoryCalendarState extends State<HistoryCalendar> {
  static DateTime _monthOf(DateTime day) => DateTime(day.year, day.month);

  late DateTime? _month = widget.selected.isEmpty
      ? null
      : _monthOf(widget.selected.last);
  bool _range = false;
  DateTime? _start;

  @override
  void didUpdateWidget(HistoryCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected.isNotEmpty && widget.selected.isEmpty) {
      _start = null;
      _range = false;
    }
  }

  void _pick(DateTime day) {
    final selected = {...widget.selected};
    if (!_range) {
      if (!selected.add(day)) selected.remove(day);
    } else {
      final start = _start;
      if (start == null) {
        setState(() => _start = day);
        return;
      }
      final (first, last) = start.isBefore(day) ? (start, day) : (day, start);
      for (var d = first; !d.isAfter(last); d = DateUtils.addDaysToDate(d, 1)) {
        selected.add(d);
      }
      setState(() {
        _start = null;
        _range = false;
      });
    }
    widget.onChanged(selected);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final material = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final months = {
      for (final day in widget.counts.keys.followedBy(widget.selected))
        _monthOf(day),
    }.toList()..sort();
    if (months.isEmpty) return const SizedBox.shrink();
    final month = months.contains(_month) ? _month! : months.last;
    final index = months.indexOf(month);
    final offset = DateUtils.firstDayOffset(month.year, month.month, material);
    final length = DateUtils.getDaysInMonth(month.year, month.month);
    void show(DateTime value) => setState(() => _month = value);

    Widget dayCell(int number) {
      final day = DateTime(month.year, month.month, number);
      final count = widget.counts[day] ?? 0;
      final selected = widget.selected.contains(day) || day == _start;
      final enabled = count > 0 || selected;
      final color = selected
          ? colors.onPrimary
          : enabled
          ? colors.onSurface
          : theme.disabledColor;
      return Semantics(
        selected: selected,
        label: '${material.formatFullDate(day)}, ${l.messageCount(count)}',
        child: TextButton(
          style: TextButton.styleFrom(
            backgroundColor: selected ? colors.primary : null,
            foregroundColor: color,
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 48),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: enabled ? () => _pick(day) : null,
          child: ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('$number'),
                  Text(
                    count > 0 ? '$count' : ' ',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: selected
                          ? colors.onPrimary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: material.previousMonthTooltip,
                  onPressed: index == 0 ? null : () => show(months[index - 1]),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: OptionButton<DateTime>(
                    title: l.filterDate,
                    options: months.reversed,
                    current: month,
                    label: material.formatMonthYear,
                    onSelected: show,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            material.formatMonthYear(month),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const Icon(Icons.arrow_drop_down),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: material.nextMonthTooltip,
                  onPressed: index == months.length - 1
                      ? null
                      : () => show(months[index + 1]),
                  icon: const Icon(Icons.chevron_right),
                ),
                FilterChip(
                  label: Text(l.calendarRange),
                  selected: _range,
                  showCheckmark: false,
                  onSelected: (value) => setState(() {
                    _range = value;
                    _start = null;
                  }),
                ),
                const SizedBox(width: 8),
              ],
            ),
            if (_range)
              Text(
                _start == null ? l.calendarRangeStart : l.calendarRangeEnd,
                style: theme.textTheme.labelMedium,
              ),
            Table(
              children: [
                TableRow(
                  children: [
                    for (var i = 0; i < 7; i++)
                      Center(
                        child: Text(
                          material.narrowWeekdays[(material
                                      .firstDayOfWeekIndex +
                                  i) %
                              7],
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                  ],
                ),
                for (var first = 1 - offset; first <= length; first += 7)
                  TableRow(
                    children: [
                      for (var n = first; n < first + 7; n++)
                        if (n >= 1 && n <= length)
                          dayCell(n)
                        else
                          const SizedBox.shrink(),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
