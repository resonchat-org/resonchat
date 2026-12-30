// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';

/// Tonal background for navigation and list panes.
Color listTrayColorOf(BuildContext context) =>
    Theme.of(context).colorScheme.surfaceContainerLow;

/// Resizable master and detail panes for desktop workspaces.
///
/// The list pane and content pane are separated by background tone, not by
/// inset cards: the list sits edge-to-edge on [listTrayColorOf] and the detail
/// canvas on `surface`.
class TwoColumnLayout extends StatefulWidget {
  const TwoColumnLayout({
    super.key,
    required this.list,
    required this.detail,
    this.listWidth = 320,
    this.resizable = false,
  });

  final Widget list;
  final Widget detail;
  final double listWidth;
  final bool resizable;

  @override
  State<TwoColumnLayout> createState() => _TwoColumnLayoutState();
}

class _TwoColumnLayoutState extends State<TwoColumnLayout> {
  late double _width = widget.listWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget pane(Widget child) =>
        AppLayout.isDesktop ? NoticePane(child: child) : child;
    return ColoredBox(
      color: scheme.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = (constraints.maxWidth * .44).clamp(0.0, 520.0);
          final minWidth = maxWidth.clamp(0.0, 268.0);
          final width = _width.clamp(minWidth, maxWidth);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: width,
                child: Material(
                  color: listTrayColorOf(context),
                  child: HeroMode(enabled: false, child: pane(widget.list)),
                ),
              ),
              if (widget.resizable)
                WorkspaceDivider(
                  key: const ValueKey('workspace-divider'),
                  onReset: () => setState(() => _width = widget.listWidth),
                  onDrag: (delta) => setState(
                    () => _width = (_width.clamp(minWidth, maxWidth) + delta)
                        .clamp(minWidth, maxWidth),
                  ),
                ),
              Expanded(child: DetailPane(child: pane(widget.detail))),
            ],
          );
        },
      ),
    );
  }
}

/// Deltas are positive toward the reading direction, including in RTL.
class WorkspaceDivider extends StatelessWidget {
  const WorkspaceDivider({
    super.key,
    required this.onDrag,
    required this.onReset,
  });
  static const width = 8.0;
  final ValueChanged<double> onDrag;
  final VoidCallback onReset;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: onReset,
      onHorizontalDragUpdate: (event) => onDrag(
        Directionality.of(context) == TextDirection.rtl
            ? -event.delta.dx
            : event.delta.dx,
      ),
      child: const SizedBox(width: width, height: double.infinity),
    ),
  );
}

/// Flat content canvas beside a tonal list or navigation pane.
class DetailPane extends StatelessWidget {
  const DetailPane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Material(color: Theme.of(context).colorScheme.surface, child: child);
}
