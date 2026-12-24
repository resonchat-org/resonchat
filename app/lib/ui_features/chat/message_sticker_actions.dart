// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Turns a chat image message into a saved custom sticker. Works for images
// already downloaded as well as remote images: an explicit user action may
// fetch the original before storing it.

import 'dart:typed_data';

import 'package:mime/mime.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';

String _imageNameFor(ChatMessage message) {
  if (message.mediaName.isNotEmpty) return message.mediaName;
  if (message.localPath.isNotEmpty) return message.localPath;
  final uri = Uri.tryParse(message.mediaUrl);
  if (uri != null && uri.path.isNotEmpty) {
    final name = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    if (name.isNotEmpty) return name;
  }
  return message.mediaUrl;
}

bool _looksLikeImage(ChatMessage message) {
  if (message.retracted) return false;
  if (message.mediaUrl.isEmpty && message.localPath.isEmpty) return false;
  final mime = message.mediaMime.toLowerCase();
  if (mime.startsWith('image/')) return true;
  final guessed = lookupMimeType(_imageNameFor(message)) ?? '';
  return guessed.toLowerCase().startsWith('image/');
}

/// Whether the message menu can offer "Save to stickers" for [message].
bool canSaveChatImageToStickers(ChatMessage message) =>
    _looksLikeImage(message);

String _stickerMimeFor(ChatMessage message, Uint8List bytes) {
  final declared = message.mediaMime.toLowerCase();
  if (declared.startsWith('image/')) return declared;
  final guessed = lookupMimeType(_imageNameFor(message)) ?? '';
  if (guessed.toLowerCase().startsWith('image/')) return guessed;
  final sniffed = sniffStickerFormat(bytes).mediaType;
  return sniffed == kUnknownMediaType ? 'image/png' : sniffed;
}

/// Saves the image in [message] into this account's custom sticker list.
///
/// Returns null when the image could not be read or is no longer available;
/// throws when an explicit download fails (network, auth, too large, ...).
Future<StickerSave?> saveChatImageToStickers({
  required String chatKey,
  required ChatMessage message,
}) async {
  if (!_looksLikeImage(message)) return null;
  final timeline = timelineFor(chatKey);
  Uint8List? bytes;
  if (timeline is MatrixTimeline) {
    bytes = await timeline.downloadImageBytes(message);
  } else {
    var path = message.localPath;
    if (path.isEmpty || !mediaStore.existsSync(path)) {
      await timeline.download(message);
      final id = int.tryParse(message.id);
      if (id != null) {
        final row = await localChat(chatKey).db.messageById(id);
        path = row?.localPath ?? '';
      }
    }
    if (path.isNotEmpty && mediaStore.existsSync(path)) {
      bytes = await mediaStore.readBytes(path);
    }
  }
  if (bytes == null || bytes.isEmpty) return null;
  return localChat(chatKey).db
      .addSticker(image: bytes, mime: _stickerMimeFor(message, bytes));
}
