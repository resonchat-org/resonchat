// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/security.dart';

/// Stable local [id] survives server echo. Remote ids are only unique within
/// this conversation. An unsent message may have no remote id yet.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.sender,
    this.eventId = '',
    this.serverId = '',
    required this.body,
    required this.timestamp,
    required this.security,
    required this.incoming,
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
  final String eventId;
  final String serverId;
  final String body;
  final DateTime timestamp;
  final MessageSecurity security;
  final bool incoming;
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

  String get anchor => eventId.isEmpty ? '__row_$id' : eventId;
  bool addresses(String target) =>
      target.isNotEmpty && (target == eventId || target == serverId);
}

typedef HistoryPage = ({int count, bool complete, String? first});

abstract interface class Timeline {
  Stream<List<ChatMessage>> watch();
  Stream<List<RoomActivity>> watchRoomActivity();
  Stream<String?> watchPreview();
  Future<int?> loadHistory();
  Future<HistoryPage?> loadOlder({required DateTime end, String? beforeId});
  Future<bool> olderHistoryExhausted();
  Future<void> setOlderHistoryExhausted(bool exhausted);
  Future<void> download(ChatMessage message, {int? maxBytes});

  /// Applies to both remote attachments and external map tiles.
  Future<bool> allowsAutomaticPreviews(ChatMessage message);
}
