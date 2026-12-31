// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:resonchat/media/image.dart';

/// Use the current frame throughout a resize or zoom gesture. Only a settled
/// size can start another decode. Panning does not change the requested size.
class DecodeSizeBuilder extends StatefulWidget {
  const DecodeSizeBuilder({
    super.key,
    required this.size,
    required this.builder,
    this.zoom,
  });

  final Size size;
  final Widget Function(Size pixels) builder;
  final TransformationController? zoom;

  @override
  State<DecodeSizeBuilder> createState() => _DecodeSizeBuilderState();
}

class _DecodeSizeBuilderState extends State<DecodeSizeBuilder> {
  Timer? _timer;
  Size? _pixels;
  Size? _pending;
  double _ratio = 1;

  @override
  void initState() {
    super.initState();
    widget.zoom?.addListener(_update);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ratio = MediaQuery.devicePixelRatioOf(context);
    _update();
  }

  @override
  void didUpdateWidget(DecodeSizeBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zoom != widget.zoom) {
      oldWidget.zoom?.removeListener(_update);
      widget.zoom?.addListener(_update);
    }
    _update();
  }

  void _update() {
    final scale = math.max(1.0, widget.zoom?.value.getMaxScaleOnAxis() ?? 1.0);
    final physical = widget.size * (_ratio * scale);
    final next = Size(
      math.max(1, physical.width.roundToDouble()),
      math.max(1, physical.height.roundToDouble()),
    );
    if (_pixels == null) {
      _pixels = next;
      return;
    }
    if (_pending == next) return;
    _timer?.cancel();
    _pending = null;
    final current = _pixels!;
    if (next == current ||
        (widget.zoom != null &&
            next.width <= current.width &&
            next.height <= current.height)) {
      return;
    }
    _pending = next;
    _timer = Timer(const Duration(milliseconds: 180), () {
      setState(() {
        _pixels = next;
        _pending = null;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.zoom?.removeListener(_update);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_pixels!);
}

class AdaptiveImage extends StatelessWidget {
  const AdaptiveImage(
    this.bytes, {
    super.key,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.errorBuilder,
    this.excludeFromSemantics = false,
    this.zoom,
  });

  final Uint8List bytes;
  final double? width;
  final double? height;
  final BoxFit fit;
  final ImageErrorWidgetBuilder? errorBuilder;
  final bool excludeFromSemantics;
  final TransformationController? zoom;

  @override
  Widget build(BuildContext context) {
    Widget sized(Size size) => DecodeSizeBuilder(
      key: ObjectKey(bytes),
      size: size,
      zoom: zoom,
      builder: (pixels) {
        final requested = DisplayImage(
          bytes,
          pixels,
          cover: fit == BoxFit.cover,
          viewer: zoom != null,
        );
        final previous = zoom == null ? null : requested.cachedPreview;
        final reuse = previous != null && previous.satisfies(requested);
        return Image(
          image: reuse ? previous : requested,
          width: width,
          height: height,
          fit: fit,
          gaplessPlayback: true,
          excludeFromSemantics: excludeFromSemantics,
          errorBuilder: errorBuilder,
          frameBuilder: previous == null || reuse
              ? null
              : (_, child, frame, _) =>
                    frame == null ? Image(image: previous, fit: fit) : child,
        );
      },
    );
    if (width?.isFinite == true && height?.isFinite == true) {
      return sized(Size(width!, height!));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.constrain(
          Size(width ?? constraints.maxWidth, height ?? constraints.maxHeight),
        );
        if (size.isFinite) return sized(size);
        final screen = MediaQuery.sizeOf(context);
        return sized(
          Size(
            size.width.isFinite ? size.width : screen.width,
            size.height.isFinite ? size.height : screen.height,
          ),
        );
      },
    );
  }
}
