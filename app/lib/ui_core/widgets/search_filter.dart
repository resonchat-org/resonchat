// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';

/// Opening a filter and clearing its current value are separate actions.
class SearchFilterButton extends StatelessWidget {
  const SearchFilterButton(
    this.label, {
    super.key,
    this.leading,
    this.dropdown = true,
    this.onPressed,
    this.onClear,
  }) : assert(onPressed != null || onClear != null);

  final String label;
  final Widget? leading;
  final bool dropdown;
  final VoidCallback? onPressed;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = onClear != null;
    final foreground = active ? scheme.onSecondaryContainer : scheme.onSurface;
    return InputChip(
      avatar: leading,
      selected: active,
      showCheckmark: false,
      backgroundColor: scheme.surface,
      selectedColor: scheme.secondaryContainer,
      side: BorderSide(
        color: active ? Colors.transparent : scheme.outlineVariant,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      labelStyle: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: foreground),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          if (dropdown && onPressed != null) ...[
            const SizedBox(width: 4),
            Icon(Icons.keyboard_arrow_down, size: 18, color: foreground),
          ],
        ],
      ),
      tooltip: label,
      onPressed: onPressed,
      deleteIcon: const Icon(Icons.close, size: 16),
      deleteIconColor: foreground,
      deleteButtonTooltipMessage: '${context.l10n.clear} $label',
      onDeleted: onClear,
    );
  }
}

class SearchTypeFilter<T extends Enum> extends StatelessWidget {
  const SearchTypeFilter({
    super.key,
    required this.value,
    required this.unfiltered,
    required this.labels,
    required this.onChanged,
    required this.title,
    this.showTitleWhenEmpty = false,
  });

  final T value;
  final T unfiltered;
  final Map<T, String> labels;
  final ValueChanged<T> onChanged;
  final String title;
  final bool showTitleWhenEmpty;

  @override
  Widget build(BuildContext context) {
    return OptionButton<T>(
      title: title,
      current: value,
      options: labels.keys,
      label: (option) => labels[option]!,
      onSelected: onChanged,
      triggerBuilder: (open) => SearchFilterButton(
        value == unfiltered && showTitleWhenEmpty ? title : labels[value]!,
        onPressed: open,
        onClear: value == unfiltered ? null : () => onChanged(unfiltered),
      ),
    );
  }
}
