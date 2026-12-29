// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Turns a chat image message into a saved custom sticker. Works for images
// already downloaded as well as remote images: an explicit user action may
// fetch the original before storing it.

import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'package:mime/mime.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/persistence/sticker_library.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_album_dialogs.dart';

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

String? _messageImageMime(ChatMessage message) {
  final declared = message.mediaMime.toLowerCase();
  if (declared.startsWith('image/')) return declared;
  final guessed = lookupMimeType(_imageNameFor(message))?.toLowerCase();
  return guessed != null && guessed.startsWith('image/') ? guessed : null;
}

bool canSaveChatImageToStickers(ChatMessage message) =>
    !message.retracted &&
    (message.mediaUrl.isNotEmpty || message.localPath.isNotEmpty) &&
    (_messageImageMime(message) != null ||
        StickerMessageMeta.parse(message.mediaName) != null);

Future<Uint8List?> _loadImage(String chatKey, ChatMessage message) async {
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
  return bytes;
}

Future<String?> saveChatImageToStickers(
  BuildContext context, {
  required String chatKey,
  required ChatMessage message,
  Uint8List? bytes,
}) async {
  final library = StickerLibrary(localChat(chatKey).db);
  final image = bytes ?? await _loadImage(chatKey, message);
  if (!context.mounted) return null;
  if (image == null || image.isEmpty) {
    throw StateError(context.l10n.unknownReason);
  }
  return saveStickerToAlbums(
    context,
    library,
    image,
    _messageImageMime(message) ?? stickerMimeType(image),
  );
}
