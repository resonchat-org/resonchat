// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/media/file_preview.dart';

ChatMessage mapXmppMessage(Message row) => ChatMessage(
  id: row.id.toString(),
  conversationId: row.chatJid,
  sender: row.sender,
  eventId: row.stanzaId,
  serverId: row.roomStanzaId,
  body: row.body,
  timestamp: row.timestamp,
  security: EncModeToken.parse(row.encMode).security,
  incoming: row.incoming,
  readBy: Set.unmodifiable(decodeReadBy(row.readBy)),
  sendStatus: row.sendStatus,
  deliveryError: row.deliveryError,
  retracted: row.retracted,
  retractedAt: row.retractedAt,
  retractedBy: row.retractedBy,
  retractedReason: row.retractedReason,
  replyTo: row.replyTo,
  replyBody: row.replyBody,
  replyAuthor: row.replyAuthor,
  threadId: row.threadId,
  threadParent: row.threadParent,
  forwardFrom: row.forwardFromJid,
  forwardAuthor: row.forwardAuthor,
  forwardBody: row.forwardBody,
  forwardOriginId: row.forwardOriginId,
  forwardStamp: row.forwardStamp,
  editedAt: row.editedAt,
  mediaUrl: row.mediaUrl,
  mediaMime: row.mediaMime,
  mediaName: row.mediaName,
  localPath: row.localPath,
  mentionsMe: row.mentionsMe,
);

class XmppTimeline implements Timeline {
  XmppTimeline(this.db, this.xmpp, this.id);
  final AppDatabase db;
  final XmppService xmpp;
  final String id;

  @override
  Stream<List<ChatMessage>> watch() => db
      .watchMessages(id)
      .map((rows) => List.unmodifiable(rows.map(mapXmppMessage)));
  @override
  Stream<String?> watchPreview() => db.watchLastMessage(id);
  @override
  Future<bool> olderHistoryExhausted() => db.mamOlderExhausted(id);
  @override
  Future<void> setOlderHistoryExhausted(bool exhausted) =>
      db.setMamOlderExhausted(id, exhausted);
  @override
  Future<int?> loadHistory() async => xmpp.fetchHistory(
    JID.fromString(id),
    group: (await db.getChat(id))?.isGroup ?? false,
  );
  @override
  Future<HistoryPage?> loadOlder({
    required DateTime end,
    String? beforeId,
  }) async => xmpp.fetchOlderHistory(
    JID.fromString(id),
    group: (await db.getChat(id))?.isGroup ?? false,
    end: end,
    beforeId: beforeId,
  );
  @override
  Future<bool> allowAutoDownload(ChatMessage message, int maxBytes) async {
    final isGroup = (await db.getChat(id))?.isGroup ?? false;
    return shouldAutoDownload(
      maxBytes: maxBytes,
      incoming: message.incoming,
      isGroup: isGroup,
      membersOnly: isGroup && xmpp.isMembersOnly(id),
    );
  }

  @override
  Future<void> download(ChatMessage message, {int? maxBytes}) async {
    if (message.conversationId != id) throw ArgumentError('Wrong conversation');
    final file = await xmpp.httpFiles.downloadToCache(
      message.mediaUrl,
      preferredName: message.mediaName.isNotEmpty
          ? message.mediaName
          : message.mediaUrl.split('/').last.split('#').first,
      maxBytes: maxBytes,
    );
    await db.setMessageLocalPath(int.parse(message.id), file.path);
  }
}
