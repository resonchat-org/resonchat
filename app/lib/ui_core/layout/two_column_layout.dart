// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

/// Inset of the conversation from the tray's top / end / bottom.
const double kSplitPaneInset = 10;

/// Left-edge radius of the split layout content (beside the rail).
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
            children: [
              SizedBox(
                width: width,
                child: HeroMode(enabled: false, child: widget.list),
              ),
              if (widget.resizable)
                MouseRegion(
                  cursor: SystemMouseCursors.resizeColumn,
                  child: GestureDetector(
                    key: const ValueKey('workspace-divider'),
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: () =>
                        setState(() => _width = widget.listWidth),
                    onHorizontalDragUpdate: (event) {
                      final delta =
                          Directionality.of(context) == TextDirection.rtl
                          ? -event.delta.dx
                          : event.delta.dx;
                      setState(
                        () =>
                            _width = (_width.clamp(minWidth, maxWidth) + delta)
                                .clamp(minWidth, maxWidth),
                      );
                    },
                    child: const SizedBox(
                      width: 8,
                      height: double.infinity,
                      child: Center(
                        child: Icon(Icons.drag_indicator, size: 12),
                      ),
                    ),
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

class DetailPane extends StatelessWidget {
  const DetailPane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final radius = BorderRadius.circular(kSplitContentRadius);
    return Padding(
      padding: const EdgeInsets.only(
        top: kSplitPaneInset,
        right: kSplitPaneInset,
        bottom: kSplitPaneInset,
      ),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: tg.separator),
        ),
        child: child,
      ),
    );
  }
}
