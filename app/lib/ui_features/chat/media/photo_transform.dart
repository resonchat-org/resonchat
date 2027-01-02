// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The normalized crop addresses the upright, straightened photo. Keep the
/// transform separate so changing the crop never resamples the original.
class PhotoTransform {
  const PhotoTransform({this.turns = 0, this.angle = 0, this.mirrored = false});

  static const maxAngle = 45.0;
  final int turns;
  final double angle;
  final bool mirrored;

  bool get isIdentity => turns == 0 && angle == 0 && !mirrored;
  Size oriented(Size source) => turns.isOdd ? source.flipped : source;

  PhotoTransform straighten(double degrees) => PhotoTransform(
    turns: turns,
    angle: degrees.clamp(-maxAngle, maxAngle),
    mirrored: mirrored,
  );

  PhotoTransform rotateLeft() =>
      PhotoTransform(turns: (turns + 3) % 4, angle: angle, mirrored: mirrored);

  // Mirror in screen coordinates even after a quarter turn.
  PhotoTransform flip() =>
      PhotoTransform(turns: (-turns) % 4, angle: -angle, mirrored: !mirrored);

  Widget apply(Widget image, Size source, Rect crop, {Rect? frame}) {
    if (isIdentity) return image;
    Widget result = mirrored
        ? Transform.flip(flipX: true, child: image)
        : image;
    if (turns != 0) result = RotatedBox(quarterTurns: turns, child: result);
    if (angle == 0) return result;
    final view = projection(source, crop);
    final center = (frame ?? crop).center;
    var scale = view.scale;
    if (frame != null && frame != crop) {
      // While a handle moves, draw the very same bounded region that will
      // be committed on release. Let the image follow an expanding frame
      // once a corner reaches its edge, rather than showing the backdrop.
      final visible = view.select(frame);
      scale = frame.width / visible.width;
      result = FractionalTranslation(
        translation: center - visible.center,
        child: result,
      );
    }
    final pivot = Alignment(2 * center.dx - 1, 2 * center.dy - 1);
    return ClipRect(
      child: Transform.scale(
        alignment: pivot,
        scale: scale,
        child: Transform.rotate(
          alignment: pivot,
          angle: view.radians,
          child: result,
        ),
      ),
    );
  }

  PhotoProjection projection(Size source, Rect crop) =>
      PhotoProjection(oriented(source), crop, angle * math.pi / 180);
}

/// Coordinates after mirror and quarter turns, before straightening. A drag
/// is measured in screen axes, but the stored source point is in photo axes.
class PhotoProjection {
  PhotoProjection(this.size, this.crop, this.radians);

  final Size size;
  final Rect crop;
  final double radians;
  late final _cos = math.cos(radians);
  late final _sin = math.sin(radians);

  // The inverse-rotated viewport in fractions of the oriented image.
  Size _footprint(Size rect) => Size(
    rect.width * _cos + rect.height * _sin.abs() / size.aspectRatio,
    rect.height * _cos + rect.width * _sin.abs() * size.aspectRatio,
  );

  // Straighten around the selected point. Near an edge, zoom just enough
  // to cover all four corners without moving the pivot away from the edge.
  late final double scale = _coverScale();

  double _coverScale() {
    if (radians == 0) return 1;
    final bounds = _footprint(crop.size);
    final center = crop.center;
    return math.max(
      1.0,
      math.max(
        bounds.width / (2 * math.min(center.dx, 1 - center.dx)),
        bounds.height / (2 * math.min(center.dy, 1 - center.dy)),
      ),
    );
  }

  /// Map both position and extent through the same inverse transform. Once
  /// committed, the crop itself includes the zoom used to cover the corners.
  Rect select(Rect viewport) {
    final delta = viewport.center - crop.center;
    final center =
        crop.center +
        Offset(
          (_cos * delta.dx + _sin * delta.dy / size.aspectRatio) / scale,
          (_cos * delta.dy - _sin * delta.dx * size.aspectRatio) / scale,
        );
    final bounds = _footprint(viewport.size);
    // Zooming out can reach the image boundary before the gesture ends.
    final fit = math.max(scale, bounds.longestSide);
    final width = viewport.width / fit, height = viewport.height / fit;
    final dx = math.max(0.0, bounds.width / fit - width) / 2;
    final dy = math.max(0.0, bounds.height / fit - height) / 2;
    return Rect.fromLTWH(
      (center.dx - width / 2).clamp(dx, math.max(dx, 1 - width - dx)),
      (center.dy - height / 2).clamp(dy, math.max(dy, 1 - height - dy)),
      width,
      height,
    );
  }
}
