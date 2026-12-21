// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

/// Decode one frame at the requested size without first decoding a full
/// resolution image. XMPP publishing requests a fixed square.
Future<Uint8List?> resizedPng(
  Uint8List source, {
  required int maxSide,
  bool square = false,
}) async {
  if (maxSide <= 0 || source.isEmpty) return null;
  ui.Codec? codec;
  ui.Image? image;
  Uint8List? thumbnail;
  try {
    codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(source),
      getTargetSize: (w, h) {
        if (square) return ui.TargetImageSize(width: maxSide, height: maxSide);
        if (w <= maxSide && h <= maxSide) {
          return const ui.TargetImageSize();
        }
        return w >= h
            ? ui.TargetImageSize(width: maxSide)
            : ui.TargetImageSize(height: maxSide);
      },
    );
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    thumbnail = png?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
  if (thumbnail == null || thumbnail.isEmpty) return null;
  return thumbnail;
}
