// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/widgets/adaptive_image.dart';

class ZoomableImage extends StatefulWidget {
  const ZoomableImage({
    super.key,
    required this.bytes,
    this.heroTag = '',
    required this.onDismiss,
    this.transformationController,
    this.minScale = 1,
    this.panEnabled = true,
    this.clipBehavior = Clip.hardEdge,
  });

  final Uint8List bytes;
  final String heroTag;
  final VoidCallback onDismiss;
  final TransformationController? transformationController;
  final double minScale;
  final bool panEnabled;
  final Clip clipBehavior;

  @override
  State<ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<ZoomableImage> {
  TransformationController? _local;

  @override
  void dispose() {
    _local?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller =
        widget.transformationController ??
        (_local ??= TransformationController());
    Widget image = AdaptiveImage(widget.bytes, zoom: controller);
    if (widget.heroTag.isNotEmpty) {
      image = Hero(tag: widget.heroTag, child: image);
    }
    return GestureDetector(
      onTap: widget.onDismiss,
      excludeFromSemantics: true,
      child: InteractiveViewer(
        transformationController: controller,
        minScale: widget.minScale,
        maxScale: 5,
        panEnabled: widget.panEnabled,
        clipBehavior: widget.clipBehavior,
        child: Center(
          // Claim only single taps on the transformed image, leaving zoom and
          // pan gestures to the viewer.
          child: GestureDetector(
            excludeFromSemantics: true,
            onTap: () {},
            child: image,
          ),
        ),
      ),
    );
  }
}
