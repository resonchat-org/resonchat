// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';

/// The message being replied to: its id, its text, and who wrote it.
typedef ChatReplyTarget = ({String id, String body, String author});

/// The local queue and protocol outcomes of [MessagingService.sendText].
class ChatSendResult {
  const ChatSendResult({
    this.sent = false,
    this.failureReason,
    this.queued = false,
  });

  /// Whether the protocol accepted the message.
  final bool sent;

  /// Set when the send was attempted and refused (page: "Not sent: …").
  final String? failureReason;

  /// True once the row is in the local DB (Conversations insert-first).
  ///
  /// The page clears the composer on [queued], even when the socket write
  /// later fails — the bubble stays with `MessageSendStatus.sendFailed`.
  final bool queued;
}

/// The upload and send outcomes of [MessagingService.sendAttachmentBytes].
class ChatAttachResult {
  const ChatAttachResult({
    this.sent = false,
    this.queued = false,
    this.failureReason,
    this.error,
    this.uploadUnavailable = false,
  });

  final bool sent;

  /// True once the attachment row is in the local DB.
  final bool queued;

  /// Set when the message was refused after upload (page: "Not sent: …").
  final String? failureReason;

  /// Set when upload or send threw.
  final String? error;

  /// The server has no XEP-0363 slot, and this sticker still needs an upload.
  final bool uploadUnavailable;
}

/// Reports the number of bytes sent for the attachment identified by [id].
typedef UploadProgress = void Function(String id, int sent, int total);

/// Adapter-specific options for a conversation, such as XMPP send confirmation.
abstract interface class SendOptions {}

/// Sends messages and updates reactions and receipts for one conversation.
///
/// Each adapter addresses replies, reconciles local sends and reports failures.
abstract interface class MessagingService {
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

  /// Checks whether this conversation currently has a route for file uploads.
  Future<bool> isUploadAvailable();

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
  });

  /// Sends a saved sticker, uploading its content when required by the adapter.
  Future<ChatAttachResult> sendSticker(
    OutgoingSticker sticker, {
    String threadId = '',
    String threadParent = '',
    required AppLocalizations l10n,
    void Function()? onQueued,
  });

  /// Interval for renewing a server-side typing lease, if it expires.
  Duration? get typingRefresh;
  Future<void> type(TypingState state);
  Future<List<ReactionGroup>> reactions(String targetId);

  /// Adds or removes the local user’s [emoji] reaction to [targetId].
  Future<bool> toggleReaction(String targetId, String emoji);

  /// Requests removal of [targetId] through the conversation’s protocol.
  Future<bool> retractMessage(String targetId);

  /// Submits [body] as an edit of [targetId].
  ///
  /// Returns null on success or a reason suitable for the failure notice.
  Future<String?> submitCorrection(
    String targetId,
    String body, {
    required AppLocalizations l10n,
  });

  /// Advance local badges and protocol receipts through the visible row.
  Future<void> markRead(ChatMessage through);
}
