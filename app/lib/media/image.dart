// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Request one scaled frame. XMPP publishing requests a fixed square.
Future<Uint8List?> resizedPng(
  Uint8List source, {
  required int maxSide,
  bool square = false,
  void Function(int width, int height, int frames)? onInfo,
}) async {
  if (maxSide <= 0 || source.isEmpty) return null;
  ui.Codec? codec;
  ui.Image? image;
  Uint8List? thumbnail;
  try {
    late int width, height;
    codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(source),
      getTargetSize: (w, h) {
        width = w;
        height = h;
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
    onInfo?.call(width, height, codec.frameCount);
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

/// Decode only the pixels needed by a fitted image. A single dimension lets
/// the codec preserve aspect ratio, including for very thin panoramas.
class DisplayImage extends MemoryImage {
  const DisplayImage(
    super.bytes,
    this.pixels, {
    this.cover = false,
    this.viewer = false,
  });

  final Size pixels;
  final bool cover;
  final bool viewer;

  // A weak association with the encoded bytes. Flutter owns the decoded
  // frame, so a cache miss never starts a second request for a placeholder.
  static final _previews =
      Expando<({DisplayImage? thumbnail, DisplayImage? detail, Size source})>();

  /// Available once the decoder has read the header, without another decode.
  Size? get sourceSize => _previews[bytes]?.source;

  DisplayImage? get cachedPreview {
    final cached = _previews[bytes];
    if (cached == null) return null;
    for (final key in [cached.detail, cached.thumbnail]) {
      if (key == null) continue;
      final status = imageCache.statusForKey(key);
      if (!status.pending && (status.keepAlive || status.live)) return key;
    }
    return null;
  }

  bool satisfies(DisplayImage requested) {
    final source = _previews[bytes]?.source;
    if (source == null || requested.bytes != bytes) return false;
    return _scale(source) >= requested._scale(source);
  }

  double _scale(Size source) {
    final x = pixels.width / source.width;
    final y = pixels.height / source.height;
    return math.min(1.0, cover ? math.max(x, y) : math.min(x, y));
  }

  ui.TargetImageSize target(int width, int height) {
    final byWidth = pixels.width * height < pixels.height * width;
    if (byWidth != cover) {
      return ui.TargetImageSize(width: math.min(width, pixels.width.ceil()));
    }
    return ui.TargetImageSize(height: math.min(height, pixels.height.ceil()));
  }

  @override
  ImageStreamCompleter loadImage(MemoryImage key, ImageDecoderCallback decode) {
    final stream = super.loadImage(
      key,
      (buffer, {getTargetSize}) => decode(
        buffer,
        getTargetSize: (w, h) {
          final previous = _previews[bytes];
          _previews[bytes] = (
            thumbnail: viewer ? previous?.thumbnail : this,
            detail: viewer ? this : previous?.detail,
            source: Size(w.toDouble(), h.toDouble()),
          );
          return target(w, h);
        },
      ),
    );
    // Only a viewer-created stream needs early eviction. A shared thumbnail
    // stays cached, and a second viewer can still finish using the same frame.
    if (viewer) {
      stream.addOnLastListenerRemovedCallback(() {
        imageCache.evict(key, includeLive: false);
      });
    }
    return stream;
  }

  @override
  bool operator ==(Object other) =>
      other is DisplayImage &&
      other.bytes == bytes &&
      other.pixels == pixels &&
      other.cover == cover;

  @override
  int get hashCode => Object.hash(bytes, pixels, cover);
}
