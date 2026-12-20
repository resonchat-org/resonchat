// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';

/// The message being replied to: its id, its text, and who wrote it.
typedef ChatReplyTarget = ({String id, String body, String author});

/// What [ChatViewModel.sendText] did.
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
  /// later fails — the bubble stays with [MessageSendStatus.sendFailed].
  final bool queued;
}

/// What [ChatViewModel.sendAttachmentBytes] did.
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

typedef UploadProgress = void Function(String id, int sent, int total);

abstract interface class SendOptions {}

/// Bound to one conversation. The protocol decides how to address replies,
/// reconcile local sends and report server-side failures.
abstract interface class MessagingService {
  Future<ChatSendResult> sendText(
    String text, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  });

  Future<bool> isUploadAvailable();
  Future<ChatAttachResult> sendAttachmentBytes(
    List<int> bytes, {
    String threadId = '',
    required String fileName,
    required UploadProgress progress,
    required AppLocalizations l10n,
    String? mimeOverride,
  });

  Future<ChatAttachResult> sendSticker(
    SavedSticker sticker, {
    String threadId = '',
    required AppLocalizations l10n,
  });

  /// Interval for renewing a server-side typing lease, if it expires.
  Duration? get typingRefresh;
  Future<void> type(TypingState state);
  Future<List<ReactionGroup>> reactions(String targetId);
  Future<bool> toggleReaction(String targetId, String emoji);
  Future<bool> retractMessage(String targetId);
  Future<String?> submitCorrection(
    String targetId,
    String body, {
    required AppLocalizations l10n,
  });

  /// Advance local badges and protocol receipts through the visible row.
  Future<void> markRead(ChatMessage through);
}
