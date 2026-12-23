// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';

/// Short settings tasks stay inside the current navigator.
Future<T?> showSettingPicker<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) {
  final desktop = AppLayout.of(context) == AppLayout.desktop;
  Widget content(BuildContext ctx) => ListTileTheme.merge(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    visualDensity: desktop ? const VisualDensity(vertical: -2) : null,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, desktop ? 4 : 0, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
              ),
              if (desktop)
                IconButton(
                  tooltip: ctx.l10n.close,
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => Navigator.pop(ctx),
                ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12),
            child: builder(ctx),
          ),
        ),
      ],
    ),
  );
  if (desktop) {
    return showDialog<T>(
      context: context,
      builder: (ctx) =>
          Dialog(child: SizedBox(width: 420, child: content(ctx))),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SafeArea(top: false, child: content(ctx)),
    ),
  );
}

Future<T?> pickSettingOption<T>(
  BuildContext context, {
  required String title,
  required T current,
  required Iterable<T> options,
  required String Function(T) label,
  String? description,
  Widget Function(T)? leading,
  String Function(T)? subtitle,
}) => showSettingPicker<T>(
  context,
  title: title,
  builder: (ctx) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (description != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(description, style: Theme.of(ctx).textTheme.bodySmall),
        ),
      for (final option in options)
        ListTile(
          leading: leading?.call(option),
          title: Text(label(option)),
          subtitle: subtitle == null ? null : Text(subtitle(option)),
          trailing: current == option
              ? Icon(Icons.check, color: Theme.of(ctx).colorScheme.primary)
              : null,
          onTap: () => Navigator.pop(ctx, option),
        ),
    ],
  ),
);

/// Keep edits local until Save. Closing the picker discards the draft.
Future<T?> editSetting<T>(
  BuildContext context, {
  required String title,
  required T current,
  required Widget Function(T, ValueChanged<T>) editor,
}) {
  var draft = current;
  return showSettingPicker<T>(
    context,
    title: title,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          editor(draft, (next) => update(() => draft = next)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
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
    required this.options,
    required this.value,
    required this.label,
    required this.onChanged,
  });
  final List<T> options;
  final T value;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final index = options.indexOf(value).clamp(0, options.length - 1);
    final current = label(options[index]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(current, style: Theme.of(context).textTheme.bodyMedium),
        ),
        Slider(
          value: index.toDouble(),
          max: (options.length - 1).toDouble(),
          divisions: options.length - 1,
          label: current,
          semanticFormatterCallback: (v) => label(options[v.round()]),
          onChanged: (v) => onChanged(options[v.round()]),
        ),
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
