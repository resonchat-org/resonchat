// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/l10n/l10n.dart';

extension MessagePreviewLabel on MessagePreview {
  String label(AppLocalizations l) {
    final type = switch (kind) {
      PreviewKind.text => null,
      PreviewKind.image => l.stickerModeImage,
      PreviewKind.audio => l.audio,
      PreviewKind.video => l.previewVideo,
      PreviewKind.sticker => l.stickerModeSticker,
      PreviewKind.file => l.file,
      PreviewKind.retracted => l.previewRetracted,
      PreviewKind.decryptionFailed => l.unableToDecrypt,
    };
    final line = type == null
        ? text
        : text.isEmpty
        ? type
        : l.previewAttachment(text, type);
    return own && line.isNotEmpty ? l.previewOwnMessage(line) : line;
  }
}
