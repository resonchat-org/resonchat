// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/muc/room_activity.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_service.dart';

ChatMessage mapXmppMessage(Message row) => ChatMessage(
  id: row.id.toString(),
  conversationId: row.chatJid,
  sender: row.sender,
  eventId: row.stanzaId,
  serverId: row.roomStanzaId,
  privateRecipient: row.privateRecipient,
  publicRoomMessage: row.publicRoomMessage,
  body: row.body,
  timestamp: row.timestamp,
  security: EncModeToken.parse(row.encMode).security,
  incoming: row.incoming,
  silentHistory: row.silentHistory,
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

/// Combines stored messages with XMPP archive pages for one conversation.
class XmppTimeline implements Timeline {
  XmppTimeline(this.db, this.xmpp, this.id, {StickerPackService? stickers})
    : _stickers = stickers ?? StickerPackService(db, xmpp);
  final StickerPackService _stickers;
  final AppDatabase db;
  final XmppService xmpp;
  final String id;

  @override
  Stream<List<ChatMessage>> watch() => db
      .watchMessages(id)
      .map((rows) => List.unmodifiable(rows.map(mapXmppMessage)));
  @override
  Stream<List<RoomActivity>> watchRoomActivity() =>
      visibleRoomActivity(db.watchRoomActivity(id));

  @override
  Stream<MessagePreview?> watchPreview() => db.watchLastMessage(id);
  @override
  Future<bool> olderHistoryExhausted() => db.mamOlderExhausted(id);
  @override
  Future<void> setOlderHistoryExhausted(bool exhausted) =>
      db.setMamOlderExhausted(id, exhausted);
  @override
  Future<int?> loadHistory() async {
    final group = (await db.getChat(id))?.isGroup ?? false;
    return xmpp.archive?.fetchHistory(JID.fromString(id), group: group);
  }

  @override
  Future<HistoryPage?> loadOlder({
    required DateTime end,
    String? beforeId,
  }) async {
    final group = (await db.getChat(id))?.isGroup ?? false;
    return xmpp.archive?.fetchOlderHistory(
      JID.fromString(id),
      group: group,
      end: end,
      beforeId: beforeId,
    );
  }

  @override
  Future<bool> allowsAutomaticPreviews(ChatMessage message) async {
    if (message.conversationId != id ||
        message.retracted ||
        xmpp.blockedJids.contains(id) ||
        await db.isBlocked(id)) {
      return false;
    }
    final chat = await db.getChat(id);
    if (chat == null) return false;
    if (chat.isGroup) return xmpp.allowsRoomPreviews(id);
    if (message.incoming &&
        JID.fromString(message.sender).toBare().toString() != id) {
      return false;
    }
    return id == xmpp.myJid || await db.knownPeer(id);
  }

  @override
  Future<void> download(ChatMessage message, {int? maxBytes}) async {
    if (message.conversationId != id) throw ArgumentError('Wrong conversation');
    if (maxBytes != null &&
        (maxBytes <= 0 || !await allowsAutomaticPreviews(message))) {
      return;
    }
    final sticker = StickerMessageMeta.parse(message.mediaName);
    if (sticker != null) {
      final ok = await _stickers.hydrateMessage(
        maxBytes: maxBytes,
        messageId: int.parse(message.id),
        meta: sticker,
        sourceUrl: message.mediaUrl,
      );
      if (!ok) throw StateError('Sticker could not be fetched');
      return;
    }
    final file = await xmpp.httpFiles.downloadToCache(
      message.mediaUrl,
      preferredName: message.mediaName.isNotEmpty
          ? message.mediaName
          : message.mediaUrl.split('/').last.split('#').first,
      maxBytes: maxBytes,
    );
    await XmppMessageStore(db).attachDownload(int.parse(message.id), file.path);
  }
}
