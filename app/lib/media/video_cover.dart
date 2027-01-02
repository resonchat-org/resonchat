// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/media/attachment_image.dart';
import 'package:resonchat/persistence/account/media_cache_dao.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/video_cover_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/video_cover_web.dart';

/// Let Flutter's image cache coalesce requests and reuse the decoded frame
/// when a message scrolls back into view.
class VideoCover extends ImageProvider<VideoCover> {
  const VideoCover(this.path, this.mime, this.pixels, {this.chatKey});
  final String? chatKey;
  final String path;
  final String mime;
  final ui.Size pixels;

  static final _decoder = Lock();

  @override
  Future<VideoCover> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(VideoCover key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: key._load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final cache = mediaCacheFor(chatKey);
    Future<MediaThumbnail?> generate() => _decoder.synchronized(() async {
      final probe = MediaProbe();
      final bytes = await extractVideoCover(
        mediaStore.openRead(path).map(probe.add),
        mime,
        cache == null ? pixels.width.ceil() : mediaThumbnailSide,
        cache == null ? pixels.height.ceil() : mediaThumbnailSide,
      );
      if (bytes == null || bytes.isEmpty) return null;
      final facts = probe.finish();
      return MediaThumbnail(
        bytes,
        size: facts.size,
        durationMs: facts.durationMs,
      );
    });
    final image = await (cache?.thumbnail(path, generate) ?? generate());
    if (image == null) {
      throw const FormatException('Video frame unavailable');
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(image.bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is VideoCover &&
      path == other.path &&
      mime == other.mime &&
      pixels == other.pixels;
  @override
  int get hashCode => Object.hash(path, mime, pixels);
}
