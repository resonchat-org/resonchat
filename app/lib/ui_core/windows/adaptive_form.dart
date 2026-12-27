// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';

enum FormSize {
  confirmation(360),
  regular(420),
  large(520);

  const FormSize(this.width);
  final double width;
}

/// Keep the route on the owning task's navigator. A cancellable operation can
/// retain this route and remove just its own progress indicator.
PopupRoute<T> adaptiveFormRoute<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  FormSize size = FormSize.regular,
  bool barrierDismissible = true,
}) {
  final themes = InheritedTheme.capture(
    from: context,
    to: Navigator.of(context).context,
  );
  if (AppLayout.of(context) == AppLayout.desktop) {
    return DialogRoute<T>(
      context: context,
      themes: themes,
      barrierDismissible: barrierDismissible,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: size.width,
          child: _FormScope(
            showClose: barrierDismissible && size != FormSize.confirmation,
            child: Builder(builder: builder),
          ),
        ),
      ),
    );
  }
  final labels = MaterialLocalizations.of(context);
  return ModalBottomSheetRoute<T>(
    capturedThemes: themes,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 560),
    isDismissible: barrierDismissible,
    enableDrag: barrierDismissible,
    showDragHandle: barrierDismissible,
    barrierLabel: labels.scrimLabel,
    barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: MediaQuery.removeViewInsets(
        context: ctx,
        removeBottom: true,
        child: SafeArea(top: false, child: Builder(builder: builder)),
      ),
    ),
  );
}

Future<T?> showAdaptiveForm<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  FormSize size = FormSize.regular,
  bool barrierDismissible = true,
}) => Navigator.of(context).push(
  adaptiveFormRoute<T>(
    context: context,
    builder: builder,
    size: size,
    barrierDismissible: barrierDismissible,
  ),
);

class _FormScope extends InheritedWidget {
  const _FormScope({required this.showClose, required super.child});
  final bool showClose;

  @override
  bool updateShouldNotify(_FormScope oldWidget) =>
      showClose != oldWidget.showClose;
}

class PanelHeader extends StatelessWidget {
  const PanelHeader({super.key, required this.title, this.close = false});
  final Widget? title;
  final bool close;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        16,
        close ? 4 : 12,
        close ? 8 : 16,
        close ? 6 : 12,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: DefaultTextStyle(
                style: theme.textTheme.titleMedium!.copyWith(
                  color: theme.colorScheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                child: title ?? const SizedBox.shrink(),
              ),
            ),
          ),
          if (close)
            IconButton(
              tooltip: context.l10n.close,
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.close, size: 18),
            ),
        ],
      ),
    );
  }
}

/// A shared header and scrollable body. Lists with their own viewport opt out
/// of the outer scroll view and receive the available height instead.
class AdaptiveDialog extends StatelessWidget {
  const AdaptiveDialog({
    super.key,
    this.title,
    required this.content,
    this.actions = const [],
    this.scrollable = true,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget? title;
  final Widget? content;
  final List<Widget> actions;
  final bool scrollable;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final close =
        context.dependOnInheritedWidgetOfExactType<_FormScope>()?.showClose ??
        false;
    final body = content == null
        ? const SizedBox(height: 12)
        : ListTileTheme.merge(
            titleTextStyle: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w500,
              color: theme.colorScheme.onSurface,
            ),
            subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
            child: Padding(padding: padding, child: content),
          );
    final buttons = Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: OverflowBar(
        alignment: MainAxisAlignment.end,
        spacing: 8,
        overflowAlignment: OverflowBarAlignment.end,
        children: actions,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null || close) PanelHeader(title: title, close: close),
        Flexible(
          child: scrollable
              ? SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [body, if (actions.isNotEmpty) buttons],
                  ),
                )
              : body,
        ),
        if (!scrollable && actions.isNotEmpty) buttons,
      ],
    );
  }
}

Future<T?> showAdaptivePanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  FormSize size = FormSize.regular,
  bool scrollable = true,
}) => showAdaptiveForm<T>(
  context: context,
  size: size,
  builder: (ctx) => AdaptiveDialog(
    title: title == null ? null : Text(title),
    scrollable: scrollable,
    padding: EdgeInsets.zero,
    content: Builder(builder: builder),
  ),
);
