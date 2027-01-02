// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/account/account_database.dart';

/// Protocol-specific interaction available during a manual send.
abstract interface class SendConfirmation {
  bool get cancelled;
}

/// Only the job survives a restart. A protocol can retain a single-use
/// preparation for immediate delivery without keeping any UI callbacks.
class PreparedDelivery {
  const PreparedDelivery(this.job);
  final OutgoingJob job;
  bool get encrypted => job.encrypted == true;
}

abstract interface class SubmissionFailure implements Exception {
  String label(AppLocalizations l);
}

enum DeliveryKind { message, notice, forward }

/// A session binds its own delivery policy to the account queue.
abstract interface class DeliveryAdapter {
  String get accountId;
  bool get ready;
  String newId();

  /// Capture the conversation policy before persisting a job. A cancelled
  /// confirmation leaves the schedule unchanged.
  Future<PreparedDelivery?> prepare(
    OutgoingJob job, {
    bool scheduling = false,
    SendConfirmation? confirm,
  });

  /// Revalidate the destination and handle existing local echoes before
  /// handing a fresh send to the common payload dispatcher.
  Future<ChatSendResult?> deliver(
    PreparedDelivery prepared, {
    required DeliveryKind kind,
    required bool Function() isClosed,
    required Future<ChatSendResult> Function(OutgoingTransport) send,
  });
}

/// A single protocol attempt, bound to a destination and transaction token.
abstract interface class OutgoingTransport {
  /// Sends [text] with optional reply and thread context.
  ///
  /// Consume [submittedDraft] with the local echo and call [onQueued] to
  /// release the composer. A queued message may still fail delivery.
  Future<ChatSendResult> sendText(
    String text, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    String? submittedDraft,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  });

  /// Uploads [bytes] as [fileName] and sends the attachment to this
  /// conversation.
  ///
  /// The [progress] callback tracks the transfer. The final result also covers
  /// failures while sending the uploaded reference.
  Future<ChatAttachResult> sendAttachmentBytes(
    List<int> bytes, {
    String threadId = '',
    String threadParent = '',
    required String fileName,
    required UploadProgress progress,
    required AppLocalizations l10n,
    String? mimeOverride,
    void Function()? onQueued,
  });

  /// Sends a saved sticker, uploading its content when required by the adapter.
  Future<ChatAttachResult> sendSticker(
    OutgoingSticker sticker, {
    String threadId = '',
    String threadParent = '',
    required AppLocalizations l10n,
    void Function()? onQueued,
  });
}
