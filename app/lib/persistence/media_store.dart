// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/domain/messaging/audio_duration.dart';
import 'package:resonchat/persistence/media_crypto.dart';
import 'package:resonchat/persistence/media_store_io.dart'
    if (dart.library.js_interop) 'package:resonchat/persistence/media_store_web.dart';

export 'package:resonchat/persistence/media_store_io.dart'
    if (dart.library.js_interop) 'package:resonchat/persistence/media_store_web.dart';

/// A completed scan uses zero when the format has no readable duration.
/// A null database field means no scan has been performed yet.
typedef MediaFacts = ({int size, int durationMs});

/// Observe plaintext already passing through an authenticated write. No
/// original bytes are retained and no second read is needed after download.
class MediaProbe {
  final _reader = AudioDurationReader();
  int _size = 0;
  Uint8List add(Uint8List block) {
    _size += block.length;
    _reader.add(block);
    return block;
  }

  MediaFacts finish() =>
      (size: _size, durationMs: _reader.finish()?.inMilliseconds ?? 0);
  static MediaFacts inspect(Uint8List bytes) =>
      (MediaProbe()..add(bytes)).finish();
}

extension MediaMetadata on MediaStore {
  Future<MediaFacts?> inspectMedia(String path) async {
    if (!existsSync(path)) return null;
    final probe = MediaProbe();
    return consumeMedia(openRead(path), probe.add, probe.finish);
  }

  Future<Duration?> audioDuration(String path) async {
    final ms = (await inspectMedia(path))?.durationMs;
    return ms == null || ms <= 0 ? null : Duration(milliseconds: ms);
  }
}
