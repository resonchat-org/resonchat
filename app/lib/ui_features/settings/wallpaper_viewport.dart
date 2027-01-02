// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/ui_features/chat/media/photo_gesture.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';

/// Manipulate the same normalized source rectangle used by the transcript.
/// Only the wallpaper repaints while the chat preview stays in place.
class WallpaperViewport extends StatefulWidget {
  const WallpaperViewport({
    super.key,
    required this.bytes,
    required this.crop,
    required this.transform,
    required this.preview,
  });

  final Uint8List bytes;
  final ValueNotifier<Rect> crop;
  final PhotoTransform transform;
  final Widget Function(Rect crop) preview;

  @override
  State<WallpaperViewport> createState() => _WallpaperViewportState();
}

class _WallpaperViewportState extends State<WallpaperViewport> {
  Size? _viewport;
  late Size _cover;
  late PhotoProjection _projection;
  late Offset _anchor;
  late double _zoom;

  Offset _fraction(Offset point) =>
      Offset(point.dx / _viewport!.width, point.dy / _viewport!.height);

  void _start(Offset focalPoint) {
    final original = wallpaperPhoto(widget.bytes).sourceSize;
    final size = context.size!;
    _viewport = null;
    if (original == null || size.isEmpty) return;
    final source = widget.transform.oriented(original);
    // BoxFit.cover also clips a free-form crop when its aspect ratio differs
    // from the screen. Start at the part actually visible, not its outer edge.
    final visible = applyBoxFit(BoxFit.cover, source, size).source;
    _cover = Size(visible.width / source.width, visible.height / source.height);
    if (_cover.shortestSide < 1 / kBackgroundMaxSide) return;
    _viewport = size;
    final rect = widget.crop.value;
    _projection = widget.transform.projection(original, rect);
    _zoom = math.max(_cover.width / rect.width, _cover.height / rect.height);
    final point = _fraction(focalPoint);
    _anchor =
        rect.center +
        Offset(
          (point.dx - .5) * _cover.width / _zoom,
          (point.dy - .5) * _cover.height / _zoom,
        );
  }

  void _update(Offset focalPoint, double scale) {
    if (_viewport == null || _viewport != context.size) return;
    final maxZoom = math.min(
      math.max(8.0, _zoom),
      _cover.shortestSide * kBackgroundMaxSide,
    );
    final zoom = (_zoom * scale).clamp(1.0, maxZoom);
    final width = _cover.width / zoom, height = _cover.height / zoom;
    final point = _fraction(focalPoint);
    widget.crop.value = _projection.select(
      Rect.fromLTWH(
        _anchor.dx - point.dx * width,
        _anchor.dy - point.dy * height,
        width,
        height,
      ),
    );
  }

  void _scale(double factor) {
    final center = context.size!.center(Offset.zero);
    _start(center);
    _update(center, factor);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.l10n.wallpaperPositionHint,
    onIncrease: () => _scale(1.25),
    onDecrease: () => _scale(.8),
    child: PhotoGesture(
      onStart: _start,
      onUpdate: (point, scale) => _update(point, scale ?? 1),
      child: ValueListenableBuilder(
        valueListenable: widget.crop,
        builder: (_, rect, _) => widget.preview(rect),
      ),
    ),
  );
}
