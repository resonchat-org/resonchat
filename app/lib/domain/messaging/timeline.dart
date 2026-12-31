// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/security.dart';

/// A room-scoped private counterpart, never a conversation address. An empty
/// identity means the message is private but the recipient is unverified.
typedef RoomRecipient = ({String room, String nick, String identity});

/// A timeline entry whose local [id] survives the server echo.
///
/// Remote IDs are scoped to the conversation. An unsent message may have no
/// remote ID yet.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.sender,
    this.queueToken,
    this.eventId = '',
    this.serverId = '',
    this.privateRecipient,
    this.publicRoomMessage = false,
    required this.body,
    required this.timestamp,
    required this.security,
    required this.incoming,
    this.silentHistory = false,
    this.readBy = const {},
    required this.sendStatus,
    this.deliveryError = '',
    this.retracted = false,
    this.retractedAt,
    this.retractedBy = '',
    this.retractedReason = '',
    this.replyTo = '',
    this.replyBody = '',
    this.replyAuthor = '',
    this.threadId = '',
    this.threadParent = '',
    this.forwardFrom = '',
    this.forwardAuthor = '',
    this.forwardBody = '',
    this.forwardOriginId = '',
    this.forwardStamp,
    this.editedAt,
    this.mediaUrl = '',
    this.mediaMime = '',
    this.mediaName = '',
    this.localPath = '',
    this.mentionsMe = false,
    this.isPoll = false,
  });
  final String id;
  final String conversationId;
  final String sender;

  /// Present only until the protocol owns the local echo.
  final String? queueToken;
  final String eventId;
  final String serverId;
  final RoomRecipient? privateRecipient;
  final bool publicRoomMessage;
  final String body;
  final DateTime timestamp;
  final MessageSecurity security;
  final bool incoming;
  final bool silentHistory;
  final Set<String> readBy;
  final int sendStatus;
  final String deliveryError;
  final bool retracted;
  final DateTime? retractedAt;
  final String retractedBy;
  final String retractedReason;
  final String replyTo;
  final String replyBody;
  final String replyAuthor;
  final String threadId;
  final String threadParent;
  final String forwardFrom;
  final String forwardAuthor;
  final String forwardBody;
  final String forwardOriginId;
  final DateTime? forwardStamp;
  final DateTime? editedAt;
  final String mediaUrl;
  final String mediaMime;
  final String mediaName;
  final String localPath;
  final bool mentionsMe;
  final bool isPoll;

  String get attachmentName => attachmentDisplayName(
    mediaName: mediaName,
    mediaUrl: mediaUrl,
    body: body,
  );

  bool get hasAttachment =>
      localPath.isNotEmpty ||
      (mediaUrl.isNotEmpty &&
          !isPlainMediaLink(
            mediaName: mediaName,
            mediaUrl: mediaUrl,
            mediaMime: mediaMime,
            inferredMime: attachmentMime,
          ));

  String get attachmentMime =>
      attachmentMimeType(mediaMime, attachmentName, fallback: localPath);

  String get anchor => eventId.isEmpty ? '__row_$id' : eventId;
  bool addresses(String target) =>
      target.isNotEmpty && (target == eventId || target == serverId);
}

/// A history fetch result with the item count, completion flag and optional
/// cursor.
typedef HistoryPage = ({int count, bool complete, String? first});

/// Reads messages, history pages and attachments for one conversation.
abstract interface class Timeline {
  /// Emits conversation snapshots as local and remote messages change.
  Stream<List<ChatMessage>> watch();

  /// Emits room events such as membership changes alongside the message stream.
  Stream<List<RoomActivity>> watchRoomActivity();
  Stream<MessagePreview?> watchPreview();

  /// Local edits and delivery events for this conversation.
  Future<List<({String kind, String value, DateTime at})>> history(
    ChatMessage message,
  );

  /// Remove a failed local echo and release any owned media.
  Future<void> discardFailed(ChatMessage message);

  /// Requests history and returns the count when the adapter supplies one.
  Future<int?> loadHistory();

  /// Requests an older page using the adapter’s cursor or time boundary [end].
  ///
  /// A null result provides no page. Only a completed page establishes that the
  /// beginning of the archive was reached.
  Future<HistoryPage?> loadOlder({required DateTime end, String? beforeId});
  Future<bool> olderHistoryExhausted();
  Future<void> setOlderHistoryExhausted(bool exhausted);

  /// Fetches the attachment for [message] subject to an optional [maxBytes]
  /// limit.
  Future<void> download(ChatMessage message, {int? maxBytes});
  Future<Uint8List?> downloadImageBytes(ChatMessage message);

  Future<PreviewAccess> previewAccess(
    ChatMessage message, {
    PreviewResource resource = PreviewResource.attachment,
  });
}

/// Only links have an outgoing exception in non-contact private chats.
/// Map tiles disclose a location to a separate server and stay opt-in
/// outside trusted conversations.
enum PreviewResource {
  attachment,
  link,
  map;

  bool allowsOwn({required bool group}) =>
      this == link || (group && this == attachment);
}

enum PreviewAccess { denied, manual, automatic }

extension AutomaticMedia on Timeline {
  Future<bool> allowsAutomaticPreviews(
    ChatMessage message, {
    PreviewResource resource = PreviewResource.attachment,
  }) async =>
      await previewAccess(message, resource: resource) ==
      PreviewAccess.automatic;
}
