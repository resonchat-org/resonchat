// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/media/image.dart';
import 'package:resonchat/persistence/account/media_cache_dao.dart';
import 'package:resonchat/persistence/media_store.dart';

/// A single preview size works across the grid and conversation layouts.
const mediaThumbnailSide = 640;

class AttachmentImage {
  const AttachmentImage(this.bytes, {required this.original});
  final Uint8List bytes;
  final bool original;

  static Future<AttachmentImage?> load(
    String path,
    MediaCacheDao? cache, {
    bool animate = true,
    Uint8List? verified,
    MediaStore? media,
  }) async {
    final store = media ?? mediaStore;
    Future<Uint8List?>? source;
    Future<Uint8List?> read() => source ??= verified == null
        ? store.readBytes(path)
        : Future.value(verified);
    if (cache != null) {
      final preview = await cache.thumbnail(path, () async {
        final bytes = await read();
        if (bytes == null) return null;
        int? width, height;
        var animated = false;
        final png = await resizedPng(
          bytes,
          maxSide: mediaThumbnailSide,
          onInfo: (w, h, frames) {
            width = w;
            height = h;
            animated = frames > 1;
          },
        );
        if (png == null) return null;
        return MediaThumbnail(
          png,
          animated: animated,
          width: width,
          height: height,
          size: bytes.length,
        );
      });
      if (preview != null && (!animate || !preview.animated)) {
        return AttachmentImage(preview.bytes, original: false);
      }
    }
    final bytes = await read();
    return bytes == null ? null : AttachmentImage(bytes, original: true);
  }
}
