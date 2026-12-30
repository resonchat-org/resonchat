// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/anchored_panel.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/motion.dart';

/// A single choice with optional controls belonging to the selected option.
class PickerOption extends StatelessWidget {
  const PickerOption({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.leading,
    this.subtitle,
    this.detail,
    this.dense = false,
  });
  final Widget title;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? leading;
  final Widget? subtitle;
  final Widget? detail;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = dense
        ? theme.textTheme.bodyMedium
        : theme.textTheme.bodyLarge;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: RepaintBoundary(
        child: Material(
          animationDuration: motionDuration(context, kMotionFast),
          color: colors.secondaryContainer.withValues(
            alpha: selected ? 0.55 : 0,
          ),
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                dense: dense,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: leading,
                title: title,
                titleTextStyle: style?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: colors.onSurface,
                ),
                subtitle: subtitle,
                subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                trailing: selected
                    ? Icon(Icons.check, color: colors.primary, size: 20)
                    : null,
                onTap: onTap,
              ),
              if (selected && detail != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  child: RepaintBoundary(child: detail),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _optionLabel(String text, Widget? child, {bool singleLine = false}) {
  if (child != null) {
    return Semantics(label: text, excludeSemantics: true, child: child);
  }
  return singleLine
      ? Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)
      : Text(text);
}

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
  Widget Function(T)? labelBuilder,
}) {
  final desktop = AppLayout.isDesktop;
  final theme = Theme.of(context);
  final choices = options.toList();
  if (choices.isEmpty) return Future.value();
  Widget row(T option, {VoidCallback? select}) => PickerOption(
    dense: desktop,
    selected: current == option,
    leading: leading?.call(option),
    title: _optionLabel(label(option), labelBuilder?.call(option)),
    subtitle: subtitle == null ? null : Text(subtitle(option)),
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

  final anchor = _anchor(context, globalAnchor);
  return showMenu<T>(
    context: context,
    semanticLabel: title,
    menuPadding: const EdgeInsets.only(bottom: 8),
    positionBuilder: (_, constraints) {
      final rect = anchor();
      return RelativeRect.fromSize(
        Rect.fromPoints(rect.bottomLeft, rect.bottomRight),
        constraints.biggest,
      );
    },
    constraints: BoxConstraints.tightFor(
      width: subtitle == null && hint == null && labelBuilder == null
          ? 248
          : 340,
    ),
    items: [
      PopupMenuItem<T>(
        enabled: false,
        padding: EdgeInsets.zero,
        child: PanelHeader(title: Text(title)),
      ),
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

Rect Function() _anchor(BuildContext context, Rect? globalAnchor) {
  final trigger = context.findRenderObject()! as RenderBox;
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  Rect position() => globalAnchor == null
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
  var last = position();
  return () {
    if (trigger.attached && trigger.hasSize && overlay.attached) {
      last = position();
    }
    return last;
  };
}

/// Swatches and emoji keep their grid in both hosts.
Future<T?> pickGrid<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
}) {
  if (!AppLayout.isDesktop) {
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
  bool showTip = false,
  double width = 340,
}) {
  final anchor = _anchor(context, null);
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context).context,
  );
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierColor: Colors.transparent,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: motionDuration(context, menuRevealDuration),
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (_, animation, _) => themes.wrap(
      LayoutBuilder(
        builder: (_, _) => AnchoredPanel(
          anchor: anchor(),
          animation: animation,
          width: width,
          preferSide: preferSide,
          showTip: showTip,
          child: Semantics(
            namesRoute: true,
            label: title,
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Builder(builder: builder),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Keep the explanation readable even when the selected value is a long URL.
class SettingSubtitle extends StatelessWidget {
  const SettingSubtitle(this.description, {super.key, this.value});
  final String description;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final current = value;
    if (current == null || current.isEmpty) return Text(description);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(description),
        const SizedBox(height: 2),
        Text(
          current,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelLarge,
        ),
      ],
    );
  }
}

/// A field inside a form, or a whole settings row when decoration is omitted.
class OptionField<T extends Object> extends StatefulWidget {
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
    this.labelBuilder,
    this.tileIcon,
    this.tileIconColor,
    this.optionSubtitle,
    this.description,
  });
  final String title;
  final T? value;
  final Iterable<T> options;
  final String Function(T) label;
  final ValueChanged<T>? onChanged;
  final InputDecoration? decoration;
  final String? hint;
  final Widget Function(T)? leading;
  final Widget Function(T)? labelBuilder;
  final IconData? tileIcon;
  final Color? tileIconColor;
  final String Function(T)? optionSubtitle;
  final String? description;

  @override
  OptionFieldState<T> createState() => OptionFieldState<T>();
}

class OptionFieldState<T extends Object> extends State<OptionField<T>> {
  /// Request a choice from this field, including during first-time setup
  /// when the field does not yet accept direct taps.
  Future<T?> pick() => pickOption(
    context,
    title: widget.title,
    options: widget.options,
    current: widget.value,
    label: widget.label,
    labelBuilder: widget.labelBuilder,
    leading: widget.leading,
    subtitle: widget.optionSubtitle,
  );

  Future<void> _open() async {
    final next = await pick();
    if (mounted &&
        next != null &&
        next != widget.value &&
        widget.options.contains(next)) {
      widget.onChanged?.call(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.value;
    final text = current == null ? widget.hint ?? '' : widget.label(current);
    final enabled = widget.onChanged != null && widget.options.isNotEmpty;
    final decoration = widget.decoration;
    final description = widget.description;
    final leading = widget.leading;
    const arrow = Icon(Icons.arrow_drop_down);
    if (decoration == null) {
      return ListTile(
        leading: widget.tileIcon == null
            ? null
            : Icon(widget.tileIcon, color: widget.tileIconColor),
        enabled: enabled,
        title: Text(widget.title),
        subtitle: description == null
            ? Text(text)
            : SettingSubtitle(description, value: text),
        trailing: arrow,
        onTap: enabled ? _open : null,
      );
    }
    return InkWell(
      onTap: enabled ? _open : null,
      child: InputDecorator(
        decoration: decoration.copyWith(
          labelText: widget.title,
          enabled: enabled,
        ),
        child: Row(
          children: [
            if (current != null && leading != null) ...[
              leading(current),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: _optionLabel(
                text,
                current == null ? null : widget.labelBuilder?.call(current),
                singleLine: true,
              ),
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
    this.leading,
    this.labelBuilder,
    this.child,
    this.triggerBuilder,
  }) : assert(child == null || triggerBuilder == null);
  final String title;
  final Iterable<T> options;
  final String Function(T) label;
  final ValueChanged<T> onSelected;
  final T? current;
  final Widget Function(T)? leading;
  final Widget Function(T)? labelBuilder;
  final Widget? child;

  /// Interactive triggers own their focus, ink and keyboard activation.
  final Widget Function(VoidCallback open)? triggerBuilder;

  @override
  Widget build(BuildContext context) {
    Future<void> open() async {
      final selected = await pickOption(
        context,
        title: title,
        options: options,
        current: current,
        label: label,
        labelBuilder: labelBuilder,
        leading: leading,
      );
      if (!context.mounted || selected == null) return;
      // The account list or allowed actions can change while the menu is open.
      final currentButton = context.widget as OptionButton<T>;
      if (currentButton.options.contains(selected)) {
        currentButton.onSelected(selected);
      }
    }

    if (triggerBuilder case final buildTrigger?) return buildTrigger(open);
    return child == null
        ? IconButton(
            tooltip: title,
            onPressed: open,
            icon: const Icon(Icons.arrow_drop_down),
          )
        : InkWell(onTap: open, child: child);
  }
}
