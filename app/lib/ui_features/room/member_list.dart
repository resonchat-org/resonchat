// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/widgets/list_search_field.dart';
import 'package:resonchat/ui_features/room/member_grid.dart';

/// Keep the query when presence or room state changes.
class MemberList<T> extends StatefulWidget {
  const MemberList({
    super.key,
    this.grid = false,
    required this.groups,
    required this.matches,
    required this.tile,
  });
  final bool grid;
  final Map<String, List<T>> groups;
  final bool Function(T, String) matches;
  final Widget Function(BuildContext, T) tile;

  @override
  State<MemberList<T>> createState() => _MemberListState<T>();
}

class _MemberListState<T> extends State<MemberList<T>> {
  String _query = '';

  Widget _members(List<T> members) {
    Widget cell(int index) =>
        Builder(builder: (anchor) => widget.tile(anchor, members[index]));
    if (!widget.grid) {
      return SliverList.builder(
        itemCount: members.length,
        itemBuilder: (_, index) => cell(index),
      );
    }
    // Build rows lazily and let wrapped names and text scaling determine height.
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      sliver: SliverLayoutBuilder(
        builder: (_, constraints) {
          final columns = (constraints.crossAxisExtent ~/ MemberGridCell.width)
              .clamp(1, members.length);
          return SliverList.builder(
            itemCount: (members.length / columns).ceil(),
            itemBuilder: (_, row) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (
                  var i = row * columns;
                  i < (row + 1) * columns && i < members.length;
                  i++
                )
                  Flexible(fit: FlexFit.loose, child: cell(i)),
              ],
            ),
          );
        },
      ),
    );
  }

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
                      _members(group.value),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

/// ListTile handles primary taps but has no secondary-tap callback.
Widget memberMenuTile(ListTile tile) {
  if (!tile.enabled || tile.onTap == null) return tile;
  return GestureDetector(onSecondaryTap: tile.onTap, child: tile);
}

/// Hover exposes identity without opening the interactive action menu.
class MemberRow extends StatelessWidget {
  const MemberRow({
    super.key,
    this.grid = false,
    required this.avatarBuilder,
    required this.name,
    required this.address,
    required this.onSelected,
  });
  final bool grid;
  final Widget Function(double radius) avatarBuilder;
  final String name, address;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      triggerMode: TooltipTriggerMode.manual,
      preferBelow: false,
      positionDelegate: grid
          ? null
          : (position) {
              final target = position.target;
              final size = position.tooltipSize;
              final left =
                  target.dx - position.targetSize.width / 2 - size.width - 8;
              if (left >= 0) {
                return Offset(
                  left,
                  (target.dy - size.height / 2).clamp(
                    0.0,
                    math.max(0.0, position.overlaySize.height - size.height),
                  ),
                );
              }
              return positionDependentBox(
                size: position.overlaySize,
                childSize: size,
                target: target,
                preferBelow: false,
                verticalOffset: position.targetSize.height / 2 + 8,
              );
            },
      excludeFromSemantics: true,
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      richMessage: WidgetSpan(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            avatarBuilder(24),
            const SizedBox(width: 10),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (address.isNotEmpty && address != name)
                      TextSpan(text: '\n$address'),
                  ],
                ),
                textAlign: TextAlign.start,
              ),
            ),
          ],
        ),
      ),
      child: grid
          ? MemberGridCell(
              name: name,
              avatar: avatarBuilder(MemberGridCell.radius),
              self: onSelected == null,
              onSelected: onSelected,
            )
          : memberMenuTile(
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                leading: avatarBuilder(16),
                title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: onSelected == null ? Text(context.l10n.you) : null,
                onTap: onSelected,
                onLongPress: onSelected,
              ),
            ),
    );
  }
}
