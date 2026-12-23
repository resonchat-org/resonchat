// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

/// Inset of the conversation from the tray's top / end / bottom.
const double kSplitPaneInset = 10;

/// Shared corner radius for split workspace surfaces.
const double kSplitContentRadius = 16;

/// Slightly deepened page background for the list tray in column mode.
Color listTrayColorOf(BuildContext context) {
  final page = context.appColors.pageBackground;
  final dark = page.computeLuminance() < 0.2;
  return Color.alphaBlend(
    Colors.black.withValues(alpha: dark ? 0.22 : 0.045),
    page,
  );
}

/// Resizable master and detail panes for desktop workspaces.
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
    return ColoredBox(
      color: listTrayColorOf(context),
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
                child: HeroMode(enabled: false, child: widget.list),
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
              Expanded(child: DetailPane(child: widget.detail)),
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
      child: const SizedBox(
        width: width,
        height: double.infinity,
        child: Center(child: Icon(Icons.drag_indicator, size: 12)),
      ),
    ),
  );
}

class DetailPane extends StatelessWidget {
  const DetailPane({super.key, required this.child, this.inset = true});

  final Widget child;
  final bool inset;

  @override
  Widget build(BuildContext context) => Padding(
    padding: inset
        ? const EdgeInsetsDirectional.only(
            top: kSplitPaneInset,
            end: kSplitPaneInset,
            bottom: kSplitPaneInset,
          )
        : EdgeInsets.zero,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(inset ? kSplitContentRadius : 0),
      child: child,
    ),
  );
}
