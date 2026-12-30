// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';

/// Null for animated or undecodable files. Only the user may create a crop.
typedef StickerImageInfo = ({int width, int height, String mime, bool ready});

StickerImageInfo? inspectStickerImage(Uint8List bytes) {
  final format = sniffStickerFormat(bytes);
  if (format.animated) return null;
  final info = stickerImageHeader(bytes);
  if (info == null || info.numFrames != 1) return null;
  final longest = info.width > info.height ? info.width : info.height;
  final shortest = info.width > info.height ? info.height : info.width;
  return (
    width: info.width,
    height: info.height,
    mime: format.mediaType,
    ready:
        kDecodableStickerTypes.contains(format.mediaType) &&
        info.width <= kStickerMaxDimension &&
        info.height <= kStickerMaxDimension &&
        longest / shortest <= kStickerMaxAspectRatio &&
        bytes.length <= kStickerSendMaxBytes,
  );
}
