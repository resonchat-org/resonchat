// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

class ZoomableImage extends StatelessWidget {
  const ZoomableImage({
    super.key,
    required this.image,
    required this.onDismiss,
    this.transformationController,
    this.minScale = 1,
    this.panEnabled = true,
    this.clipBehavior = Clip.hardEdge,
  });

  final Widget image;
  final VoidCallback onDismiss;
  final TransformationController? transformationController;
  final double minScale;
  final bool panEnabled;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onDismiss,
    excludeFromSemantics: true,
    child: InteractiveViewer(
      transformationController: transformationController,
      minScale: minScale,
      maxScale: 5,
      panEnabled: panEnabled,
      clipBehavior: clipBehavior,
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
