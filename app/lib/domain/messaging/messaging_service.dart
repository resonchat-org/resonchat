// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';

/// The local queue and protocol outcomes of sending text.
class ChatSendResult {
  const ChatSendResult({
    this.sent = false,
    this.failureReason,
    this.queued = false,
  });

  /// A local echo, queued task or successful send owns the submitted content.
  bool get retained => queued || sent;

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

/// The upload and send outcomes of sending media.
class ChatAttachResult extends ChatSendResult {
  const ChatAttachResult({
    super.sent,
    super.queued,
    super.failureReason,
    this.error,
    this.uploadUnavailable = false,
  });

  /// Set when upload or send threw.
  final String? error;

  /// The server has no XEP-0363 slot, and this sticker still needs an upload.
  final bool uploadUnavailable;
}

/// Reports the number of bytes sent for the attachment identified by [id].
typedef UploadProgress = void Function(String id, int sent, int total);

/// Adapter-specific options for a conversation, such as XMPP send confirmation.
abstract interface class SendOptions {}

/// Conversation actions on existing events. New messages go through Outbox.
abstract interface class MessagingService {
  /// Retry a failed local echo in its original conversation.
  Future<bool> retry(ChatMessage message, AppLocalizations l, {String? edited});

  /// Checks whether this conversation currently has a route for file uploads.
  Future<bool> isUploadAvailable();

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
