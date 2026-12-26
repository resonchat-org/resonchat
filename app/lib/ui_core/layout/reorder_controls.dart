// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';

/// Use the same destination indices as ReorderableListView.onReorderItem.
class ReorderControls extends StatelessWidget {
  const ReorderControls({
    super.key,
    required this.index,
    required this.count,
    required this.onReorder,
  });

  final int index;
  final int count;
  final ReorderCallback onReorder;

  @override
  Widget build(BuildContext context) {
    if (AppLayout.of(context) != AppLayout.desktop) {
      return ReorderableDragStartListener(
        index: index,
        child: Icon(
          Icons.drag_handle,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );
    }
    final labels = WidgetsLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: labels.reorderItemUp,
          icon: const Icon(Icons.arrow_upward),
          onPressed: index == 0 ? null : () => onReorder(index, index - 1),
        ),
        IconButton(
          tooltip: labels.reorderItemDown,
          icon: const Icon(Icons.arrow_downward),
          onPressed: index + 1 == count
              ? null
              : () => onReorder(index, index + 1),
        ),
      ],
    );
  }
}
