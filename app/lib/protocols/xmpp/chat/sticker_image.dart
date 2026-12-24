// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Reads pixel dimensions from encoded sticker bytes, or null when the image
/// cannot be decoded.
///
/// Sticker metadata needs honest dimensions; using the decoder's own first
/// frame is the only way this client can publish a measurement instead of
/// repeating whatever a pack claimed.
({int width, int height})? stickerPixelDimensions(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  try {
    final image = img.decodeImage(bytes);
    if (image == null) return null;
    return (width: image.width, height: image.height);
  } catch (_) {
    return null;
  }
}
