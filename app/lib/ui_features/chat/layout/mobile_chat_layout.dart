// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart';

import 'package:material_ui/material_ui.dart';

/// Mobile chat chrome overlays the transcript: the header, pinned strip and
/// composer stay fixed while messages scroll underneath them.
class MobileChatLayout extends StatefulWidget {
  const MobileChatLayout({
    super.key,
    required this.topInset,
    required this.top,
    required this.bottom,
    required this.transcriptBuilder,
    this.scrollButton,
  });

  final double topInset;
  final Widget top;
  final Widget bottom;
  final Widget Function(EdgeInsets padding) transcriptBuilder;
  final Widget? scrollButton;

  @override
  State<MobileChatLayout> createState() => _MobileChatLayoutState();
}

class _MobileChatLayoutState extends State<MobileChatLayout> {
  double _topHeight = 0;
  double _bottomHeight = 0;

  void _onTopSize(Size size) {
    if (!mounted || (size.height - _topHeight).abs() < 0.5) return;
    setState(() => _topHeight = size.height);
  }

  void _onBottomSize(Size size) {
    if (!mounted || (size.height - _bottomHeight).abs() < 0.5) return;
    setState(() => _bottomHeight = size.height);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.transcriptBuilder(
          EdgeInsets.fromLTRB(
            0,
            widget.topInset + _topHeight + 8,
            0,
            _bottomHeight + 8,
          ),
        ),
        Positioned(
          top: widget.topInset,
          left: 0,
          right: 0,
          child: _MeasureSize(onChange: _onTopSize, child: widget.top),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _MeasureSize(onChange: _onBottomSize, child: widget.bottom),
        ),
        if (widget.scrollButton != null)
          Positioned(
            right: 16,
            bottom: _bottomHeight + 12,
            child: widget.scrollButton!,
          ),
      ],
    );
  }
}

class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasureSize render) {
    render.onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  _RenderMeasureSize(this.onChange);

  ValueChanged<Size> onChange;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    final next = size;
    if (next == _last) return;
    _last = next;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(next));
  }
}
