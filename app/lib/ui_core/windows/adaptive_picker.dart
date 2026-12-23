// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';

/// Pass the trigger's context, not the surrounding page's context.
Future<T?> pickOption<T extends Object>(
  BuildContext context, {
  required String title,
  required Iterable<T> options,
  required String Function(T) label,
  T? current,
  Rect? globalAnchor,
  String? description,
  Widget Function(T)? leading,
  String Function(T)? subtitle,
}) {
  final desktop = AppLayout.of(context) == AppLayout.desktop;
  final theme = Theme.of(context);
  final choices = options.toList();
  if (choices.isEmpty) return Future.value();
  Widget row(T option, {VoidCallback? select}) => ListTile(
    dense: desktop,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    leading: leading?.call(option),
    title: Text(label(option)),
    subtitle: subtitle == null ? null : Text(subtitle(option)),
    trailing: current == option
        ? Icon(Icons.check, color: theme.colorScheme.primary, size: 18)
        : null,
    onTap: select,
  );
  final hint = description == null
      ? null
      : Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text(description, style: theme.textTheme.bodySmall),
        );
  if (!desktop) {
    return showAdaptivePanel<T>(
      context: context,
      title: title,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?hint,
          for (final option in choices)
            row(option, select: () => Navigator.pop(ctx, option)),
        ],
      ),
    );
  }

  return showMenu<T>(
    context: context,
    semanticLabel: title,
    positionBuilder: _position(context, globalAnchor: globalAnchor),
    constraints: BoxConstraints.tightFor(
      width: subtitle == null && hint == null ? 248 : 340,
    ),
    items: [
      if (hint != null)
        PopupMenuItem<T>(enabled: false, padding: EdgeInsets.zero, child: hint),
      for (final option in choices)
        PopupMenuItem<T>(
          value: option,
          padding: EdgeInsets.zero,
          height: 40,
          child: row(option),
        ),
    ],
  );
}

PopupMenuPositionBuilder _position(
  BuildContext context, {
  Rect? globalAnchor,
  double? sideWidth,
}) {
  final trigger = context.findRenderObject()! as RenderBox;
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  RelativeRect position() {
    final bounds = Offset.zero & overlay.size;
    final anchor = globalAnchor == null
        ? Rect.fromPoints(
            trigger.localToGlobal(Offset.zero, ancestor: overlay),
            trigger.localToGlobal(
              trigger.size.bottomRight(Offset.zero),
              ancestor: overlay,
            ),
          )
        : Rect.fromPoints(
            overlay.globalToLocal(globalAnchor.topLeft),
            overlay.globalToLocal(globalAnchor.bottomRight),
          );
    if (sideWidth != null) {
      const gap = 4.0;
      final left = anchor.left;
      final right = bounds.width - anchor.right;
      if (left >= sideWidth + gap + 8 || right >= sideWidth + gap + 8) {
        final x = left > right
            ? anchor.left - gap - sideWidth
            : anchor.right + gap;
        return RelativeRect.fromRect(
          Rect.fromLTWH(x, anchor.top, sideWidth, 0),
          bounds,
        );
      }
    }
    return RelativeRect.fromRect(
      Rect.fromPoints(anchor.bottomLeft, anchor.bottomRight),
      bounds,
    );
  }

  var last = position();
  return (_, _) {
    if (trigger.attached && trigger.hasSize) last = position();
    return last;
  };
}

/// Swatches and emoji keep their grid in both hosts.
Future<T?> pickGrid<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
}) {
  if (AppLayout.of(context) != AppLayout.desktop) {
    return showAdaptivePanel<T>(
      context: context,
      title: title,
      builder: builder,
    );
  }
  return showAnchoredPanel<T>(context: context, title: title, builder: builder);
}

/// Contextual actions stay attached to the selected row or avatar on all platforms.
Future<T?> showAnchoredPanel<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  bool preferSide = false,
  double width = 340,
}) {
  return showMenu<T>(
    context: context,
    semanticLabel: title,
    positionBuilder: _position(context, sideWidth: preferSide ? width : null),
    constraints: BoxConstraints.tightFor(width: width),
    items: [_PanelEntry<T>(builder)],
  );
}

class _PanelEntry<T> extends PopupMenuEntry<T> {
  const _PanelEntry(this.builder);
  final WidgetBuilder builder;
  @override
  double get height => 0;
  @override
  bool represents(T? value) => false;
  @override
  State<_PanelEntry<T>> createState() => _PanelEntryState<T>();
}

class _PanelEntryState<T> extends State<_PanelEntry<T>> {
  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// A field inside a form, or a whole settings row when decoration is omitted.
class OptionField<T extends Object> extends StatelessWidget {
  const OptionField({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.label,
    required this.onChanged,
    this.decoration,
    this.hint,
    this.leading,
  });
  final String title;
  final T? value;
  final Iterable<T> options;
  final String Function(T) label;
  final ValueChanged<T>? onChanged;
  final InputDecoration? decoration;
  final String? hint;
  final Widget Function(T)? leading;

  @override
  Widget build(BuildContext context) {
    final current = value;
    final text = current == null ? hint ?? '' : label(current);
    final enabled = onChanged != null && options.isNotEmpty;
    Future<void> open() async {
      final next = await pickOption(
        context,
        title: title,
        options: options,
        current: current,
        label: label,
        leading: leading,
      );
      if (context.mounted && next != null && next != current) {
        onChanged?.call(next);
      }
    }

    const arrow = Icon(Icons.arrow_drop_down);
    if (decoration == null) {
      return ListTile(
        enabled: enabled,
        title: Text(title),
        subtitle: Text(text),
        trailing: arrow,
        onTap: enabled ? open : null,
      );
    }
    return InkWell(
      onTap: enabled ? open : null,
      child: InputDecorator(
        decoration: decoration!.copyWith(labelText: title, enabled: enabled),
        child: Row(
          children: [
            if (current != null && leading != null) ...[
              leading!(current),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            arrow,
          ],
        ),
      ),
    );
  }
}

/// Anchors a choice to the icon, chip or text that opened it.
class OptionButton<T extends Object> extends StatelessWidget {
  const OptionButton({
    super.key,
    required this.title,
    required this.options,
    required this.label,
    required this.onSelected,
    this.current,
    this.child,
  });
  final String title;
  final Iterable<T> options;
  final String Function(T) label;
  final ValueChanged<T> onSelected;
  final T? current;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    Future<void> open() async {
      final selected = await pickOption(
        context,
        title: title,
        options: options,
        current: current,
        label: label,
      );
      if (context.mounted && selected != null) onSelected(selected);
    }

    return child == null
        ? IconButton(
            tooltip: title,
            onPressed: open,
            icon: const Icon(Icons.arrow_drop_down),
          )
        : InkWell(onTap: open, child: child);
  }
}
