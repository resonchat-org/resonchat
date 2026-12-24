// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:mime/mime.dart';

import 'package:resonchat/domain/messaging/sticker_pack.dart';

String stickerMimeType(Uint8List bytes) =>
    lookupMimeType('image', headerBytes: bytes) ?? 'image/png';

/// Inspect the real header before using dimensions advertised by a sender.
img.DecodeInfo? stickerImageHeader(Uint8List bytes) {
  try {
    final info = img.findDecoderForData(bytes)?.startDecode(bytes);
    if (info == null ||
        info.width <= 0 ||
        info.height <= 0 ||
        info.width * info.height > 40000000) {
      return null;
    }
    return info;
  } catch (_) {
    return null;
  }
}

/// A single selection, including the mode chosen before an offline send.
/// For a pack selection only the selected item's metadata travels with it.
class OutgoingSticker {
  const OutgoingSticker(
    this.bytes, {
    required this.asImage,
    this.resourceId,
    this.pack,
  });
  final Uint8List bytes;
  final bool asImage;
  final int? resourceId;
  final StickerPackRecord? pack;

  OutgoingSticker asImageAttachment() =>
      OutgoingSticker(bytes, asImage: true, resourceId: resourceId, pack: pack);

  // Keep the persisted outbox key stable across the resource ID rename.
  Map<String, Object?> toJson() => {
    'asImage': asImage,
    if (resourceId != null) 'savedId': resourceId,
    if (pack != null) 'pack': pack!.toJson(),
  };

  factory OutgoingSticker.fromJson(Map data, Uint8List bytes) =>
      OutgoingSticker(
        bytes,
        asImage: data['asImage'] == true,
        resourceId: data['savedId'] as int?,
        pack: StickerPackRecord.fromJson(data['pack']),
      );
}

/// Local albums use integer IDs. XMPP packs are identified by their URI.
class StickerAlbum {
  const StickerAlbum({required this.id, required this.name});
  final int id;
  final String name;
  bool get isDefault => id == defaultStickerAlbumId;
}

const defaultStickerAlbumId = 1;
const defaultStickerAlbum = StickerAlbum(id: defaultStickerAlbumId, name: '');

/// A composer selection always has exactly one source.
sealed class StickerSource {
  const StickerSource();
}

/// Only the selected item's metadata is needed for an online send.
class PackSticker extends StickerSource {
  PackSticker(StickerPackRecord pack, int index)
    : record = pack.copyWith(
        pack: pack.pack.copyWith(items: [pack.pack.items[index]]),
      );
  final StickerPackRecord record;
}

/// An album membership points to the same resource across all send modes.
class AlbumSticker extends StickerSource {
  const AlbumSticker({
    required this.albumId,
    required this.resourceId,
    required this.image,
  });
  final int albumId;
  final int resourceId;
  final Uint8List image;

  OutgoingSticker outgoing({required bool asImage}) =>
      OutgoingSticker(image, asImage: asImage, resourceId: resourceId);
}

class StickerSaveResult {
  const StickerSaveResult({
    required this.resourceId,
    required this.alreadySaved,
  });

  final int resourceId;

  /// Every selected album already contained this resource.
  final bool alreadySaved;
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
