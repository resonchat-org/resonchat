// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

extension MessagePreviewLabel on MessagePreview {
  (IconData?, String) _type(AppLocalizations l) => switch (kind) {
    PreviewKind.image => (Icons.image_outlined, l.stickerModeImage),
    PreviewKind.audio => (Icons.audio_file_outlined, l.audio),
    PreviewKind.video => (Icons.videocam_outlined, l.previewVideo),
    PreviewKind.sticker => (Icons.sticky_note_2_outlined, l.stickerModeSticker),
    PreviewKind.file => (Icons.insert_drive_file_outlined, l.file),
    PreviewKind.retracted => (null, l.previewRetracted),
    PreviewKind.decryptionFailed => (null, l.unableToDecrypt),
    PreviewKind.text => (null, text),
  };

  TextSpan span(AppLocalizations l, {TextStyle? style, bool isGroup = false}) {
    final (icon, type) = _type(l);
    final sender = own
        ? l.you
        : isGroup
        ? senderName
        : '';
    final prefix = sender.isEmpty ? '' : '$sender: ';
    if (icon == null || text.isEmpty) {
      return colorEmojiSpan(type.isEmpty ? '' : '$prefix$type', style: style);
    }
    return TextSpan(
      style: style,
      children: [
        ...colorEmojiSpans(prefix, style: style),
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 4),
            child: Icon(
              icon,
              size: 16,
              color: style?.color,
              semanticLabel: type,
            ),
          ),
        ),
        ...colorEmojiSpans(text, style: style),
      ],
    );
  }
}
