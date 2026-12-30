// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';

/// Keep edits local until Save. Closing the picker discards the draft.
Future<T?> editSetting<T>(
  BuildContext context, {
  required String title,
  required T current,
  required Widget Function(T, ValueChanged<T>) editor,
}) {
  var draft = current;
  return showAdaptivePanel<T>(
    context: context,
    title: title,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          editor(draft, (next) => update(() => draft = next)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton(
              onPressed: () => Navigator.pop(ctx, draft),
              child: Text(ctx.l10n.save),
            ),
          ),
        ],
      ),
    ),
  );
}

class SettingSlider<T> extends StatelessWidget {
  const SettingSlider({
    super.key,
    this.showLabels = true,
    required this.options,
    required this.value,
    required this.label,
    required this.onChanged,
  });
  final bool showLabels;
  final List<T> options;
  final T value;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final index = options.indexOf(value).clamp(0, options.length - 1);
    final current = label(options[index]);
    final slider = Slider(
      value: index.toDouble(),
      max: (options.length - 1).toDouble(),
      divisions: options.length - 1,
      label: current,
      semanticFormatterCallback: (v) => label(options[v.round()]),
      onChanged: (v) => onChanged(options[v.round()]),
    );
    if (!showLabels) return slider;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            current,
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: Theme.of(context).colorScheme.primary),
          ),
        ),
        slider,
        DefaultTextStyle.merge(
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text(label(options.first))),
                Expanded(
                  child: Text(label(options.last), textAlign: TextAlign.end),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
