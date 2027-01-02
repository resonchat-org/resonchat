// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:image/image.dart' as img;

import 'package:resonchat/media/image.dart';
import 'package:resonchat/persistence/constants.dart';

/// Reuse the same bounded decode for cropping, preview and the transcript.
DisplayImage wallpaperPhoto(Uint8List original) =>
    DisplayImage(original, ui.Size.square(kBackgroundMaxSide.toDouble()));

/// Only a bounded, decodable still image can replace a saved wallpaper.
/// The encrypted source is never re-encoded, cropped or filtered.
class WallpaperImage {
  const WallpaperImage._(this.bytes);
  final Uint8List bytes;

  static Future<WallpaperImage> read(Stream<Uint8List> input) async {
    final data = BytesBuilder(copy: false);
    await for (final chunk in input) {
      if (data.length + chunk.length > kBackgroundMaxBytes) {
        throw const FormatException();
      }
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    if (bytes.isEmpty) throw const FormatException();
    // Web does not expose encoded ImageDescriptor dimensions and its size
    // callback runs after decoding. Reject oversized headers beforehand.
    void checkSize(int width, int height) {
      if (width <= 0 || height <= 0 || width * height > 40000000) {
        throw const FormatException();
      }
    }

    if (kIsWeb) {
      final info = img.findDecoderForData(bytes)?.startDecode(bytes);
      if (info == null || info.numFrames > 1) throw const FormatException();
      checkSize(info.width, info.height);
    }

    // Check the actual frame too: truncated files may have valid headers.
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (w, h) {
        checkSize(w, h);
        return wallpaperPhoto(bytes).target(w, h);
      },
    );
    try {
      if (codec.frameCount != 1) throw const FormatException();
      (await codec.getNextFrame()).image.dispose();
      // WebCrypto and browser image codecs need a native Uint8Array, not a
      // Dart unmodifiable wrapper. Keep a private copy of the picked bytes.
      return WallpaperImage._(
        kIsWeb ? Uint8List.fromList(bytes) : bytes.asUnmodifiableView(),
      );
    } finally {
      codec.dispose();
    }
  }
}
