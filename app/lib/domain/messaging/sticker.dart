// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

typedef SavedSticker = ({int id, Uint8List image});

class StickerSave {
  const StickerSave({required this.id, required this.hashMatched});

  final int id;

  /// An existing row already had this exact image hash.
  final bool hashMatched;
}

/// The XEP-0449 facts carried on one sticker message.
///
/// Chat rows keep their wire fields in the existing columns: the `<desc/>`
/// travels as the body, the first fetchable `<url-data/>` as the media URL and
/// the declared type as the media MIME. This small value rides in the media
/// name (a sticker has no meaningful file name) so the bubble knows it is a
/// sticker instead of a rectangular photo attachment and can verify the bytes
/// it fetches later.
class StickerMessageMeta {
  const StickerMessageMeta({
    this.packUri = '',
    this.algorithm = '',
    this.hashValue = '',
    this.mediaType = '',
    this.description = '',
    this.size = 0,
    this.width = 0,
    this.height = 0,
  });

  static const _prefix = 'sticker:v1:';

  /// Pack URI (`xmpp:…?pubsub;…`) the sticker says it belongs to, if any.
  final String packUri;

  /// XEP-0300 algorithm (`sha-256` / `sha-1`), empty when none was published.
  final String algorithm;

  /// XEP-0300 hash value as published.
  final String hashValue;

  /// Declared media type.
  final String mediaType;

  /// `<desc/>`: the textual fallback.
  final String description;

  /// Declared byte size, or 0 when not published.
  final int size;

  /// Declared dimensions, or 0 when not published.
  final int width;
  final int height;

  bool get hasIntegrity => algorithm.isNotEmpty && hashValue.isNotEmpty;

  String encode() {
    final data = <String, Object?>{
      'u': packUri,
      'a': algorithm,
      'h': hashValue,
      'm': mediaType,
      'd': description,
      's': size,
      'w': width,
      'g': height,
    };
    return '$_prefix${base64Url.encode(utf8.encode(jsonEncode(data)))}';
  }

  static StickerMessageMeta? parse(String mediaName) {
    if (!mediaName.startsWith(_prefix)) return null;
    try {
      final raw = mediaName.substring(_prefix.length);
      final padded = base64Url.normalize(raw);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(padded)));
      if (decoded is! Map) return null;
      int asInt(Object? value) => value is int
          ? value
          : (value is num ? value.toInt() : int.tryParse('$value') ?? 0);
      String asText(Object? value) => value is String ? value : '';
      return StickerMessageMeta(
        packUri: asText(decoded['u']),
        algorithm: asText(decoded['a']),
        hashValue: asText(decoded['h']),
        mediaType: asText(decoded['m']),
        description: asText(decoded['d']),
        size: asInt(decoded['s']),
        width: asInt(decoded['w']),
        height: asInt(decoded['g']),
      );
    } catch (_) {
      // A marker that cannot be decoded is not worth a crash: callers simply
      // treat the row as an ordinary attachment.
      return null;
    }
  }
}
