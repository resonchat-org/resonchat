// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/list_search_field.dart';

/// Keep the query when presence or room state changes.
class MemberList<T> extends StatefulWidget {
  const MemberList({
    super.key,
    required this.groups,
    required this.matches,
    required this.tile,
  });
  final Map<String, List<T>> groups;
  final bool Function(T, String) matches;
  final Widget Function(BuildContext, T) tile;

  @override
  State<MemberList<T>> createState() => _MemberListState<T>();
}

class _MemberListState<T> extends State<MemberList<T>> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final count = widget.groups.values.fold<int>(
      0,
      (total, list) => total + list.length,
    );
    final groups = <String, List<T>>{};
    for (final entry in widget.groups.entries) {
      final matches = _query.isEmpty
          ? entry.value
          : entry.value.where((m) => widget.matches(m, _query)).toList();
      if (matches.isNotEmpty) groups[entry.key] = matches;
    }
    final search = MaterialLocalizations.of(context).searchFieldLabel;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: ListSearchField(
            hint: '$search ($count)',
            onChanged: (text) =>
                setState(() => _query = text.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: groups.isEmpty
              ? Center(child: Text(context.l10n.noContactsMatch))
              : CustomScrollView(
                  key: ValueKey(_query),
                  primary: false,
                  slivers: [
                    for (final group in groups.entries) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
                          child: Text(
                            '${group.key} (${group.value.length})',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ),
                      ),
                      SliverList.builder(
                        itemCount: group.value.length,
                        itemBuilder: (_, index) => Builder(
                          builder: (anchor) =>
                              widget.tile(anchor, group.value[index]),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
