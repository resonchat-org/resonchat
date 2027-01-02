// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:mime/mime.dart';

import 'package:resonchat/domain/messaging/sticker.dart';

/// The message being replied to: its id, its text, and who wrote it.
typedef ChatReplyTarget = ({String id, String body, String author});

typedef ThreadTarget = ({String id, String parent});

/// The token survives retries and replacement of a Matrix echo by a server ID.
typedef OutgoingId = ({String accountId, String conversationId, String token});

/// One submission. A batch of forwards has one identity per resulting message.
final class OutgoingMessage {
  OutgoingMessage(
    this.id,
    this.content, {
    this.thread,
    this.reply,
    this.privateRecipient,
  }) {
    if (id.accountId.trim().isEmpty ||
        id.conversationId.trim().isEmpty ||
        id.token.trim().isEmpty) {
      throw ArgumentError('Missing outgoing message identity');
    }
    if (thread?.id.trim().isEmpty == true ||
        reply?.id.trim().isEmpty == true ||
        privateRecipient?.trim().isEmpty == true) {
      throw ArgumentError('Empty outgoing message target');
    }
  }

  final OutgoingId id;
  final OutgoingContent content;
  final ThreadTarget? thread;
  final ChatReplyTarget? reply;

  /// An occupant in a group conversation. Never fall back to a group send.
  final String? privateRecipient;
}

sealed class OutgoingContent {
  const OutgoingContent();
}

final class TextContent extends OutgoingContent {
  const TextContent(this.text, {this.submittedDraft});
  final String text;

  /// Exact composer value before formatting. Absent for automatic messages.
  final String? submittedDraft;
}

final class AttachmentContent extends OutgoingContent {
  AttachmentContent(List<int> bytes, {required this.fileName, String? mimeType})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView(),
      // Shares can have generated names with no extension.
      mimeType =
          mimeType ??
          (lookupMimeType('', headerBytes: bytes) == 'image/gif'
              ? 'image/gif'
              : null);

  final Uint8List bytes;
  final String fileName;
  final String? mimeType;
}

final class StickerContent extends OutgoingContent {
  StickerContent(OutgoingSticker source)
    : sticker = OutgoingSticker(
        Uint8List.fromList(source.bytes).asUnmodifiableView(),
        asImage: source.asImage,
        resourceId: source.resourceId,
        pack: source.pack,
      );

  final OutgoingSticker sticker;
}

/// Forwarding resolves and validates the source before dispatch. Hold the
/// resolved payload for this attempt only, never replay an unverified source.
final class ForwardContent {
  const ForwardContent.text(this.body) : attachment = null;
  ForwardContent.file(AttachmentContent file)
    : body = file.fileName,
      attachment = file;
  final String body;
  final AttachmentContent? attachment;
}

/// Terminal result of local submission. Delivery proceeds independently.
sealed class SubmissionResult {
  const SubmissionResult();
}

final class Accepted extends SubmissionResult {
  const Accepted(this.id, {this.queued = false});
  final bool queued;
  final OutgoingId id;
}

final class Cancelled extends SubmissionResult {
  const Cancelled();
}

final class Rejected extends SubmissionResult {
  const Rejected(this.reason);
  final String reason;
}
