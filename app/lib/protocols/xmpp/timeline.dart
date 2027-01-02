// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/account/outgoing_timeline.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/muc/room_activity.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_service.dart';

ChatMessage mapXmppMessage(Message row, {String localPath = ''}) => ChatMessage(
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
  localPath: localPath,
  mentionsMe: row.mentionsMe,
);

/// Combines stored messages with XMPP archive pages for one conversation.
class XmppTimeline implements Timeline {
  XmppTimeline(this.db, this.xmpp, this.id, {StickerPackService? stickers})
    : _stickers = stickers ?? StickerPackService(db, xmpp);
  final StickerPackService _stickers;
  final AccountDatabase db;

  Future<List<RecentMessageThread>> recentThreads() =>
      db.messagesDao.recentMessageThreads(id);

  Future<void> clearHistory() async {
    final result = await db.messagesDao.clearChatMessages(id);
    await mediaStore.deletePaths(result.paths);
  }

  @override
  Future<Uint8List?> downloadImageBytes(ChatMessage message) async {
    if (message.conversationId != id) return null;
    var path = message.localPath;
    if (path.isEmpty || !mediaStore.existsSync(path)) {
      final localId = int.tryParse(message.id);
      if (localId == null) return null;
      await download(message);
      final row = await db.messagesDao.messageById(localId);
      if (row == null || row.chatJid != id) return null;
      path = await db.downloadsDao.path(row.downloadKey) ?? '';
    }
    if (path.isEmpty || !mediaStore.existsSync(path)) return null;
    return mediaStore.readBytes(path);
  }

  @override
  Future<List<({String kind, String value, DateTime at})>> history(
    ChatMessage message,
  ) async {
    if (message.conversationId != id) return [];
    return db.messagesDao.messageHistory(int.parse(message.id));
  }

  @override
  Future<void> discardFailed(ChatMessage message) async {
    if (message.conversationId != id || message.incoming) return;
    final result = await db.messagesDao.discardFailed(
      int.parse(message.id),
      id,
    );
    await mediaStore.deletePaths(result.paths);
  }

  final XmppService xmpp;
  final String id;

  @override
  Stream<List<ChatMessage>> watch() => outgoingTimeline(
    db,
    id,
    db.messagesDao
        .watchTimeline(id)
        .map(
          (rows) => List<ChatMessage>.unmodifiable(
            rows.map((r) => mapXmppMessage(r.message, localPath: r.path)),
          ),
        ),
    sender: 'me',
    decodeRecipient: decodeRecipient,
  );
  @override
  Stream<List<RoomActivity>> watchRoomActivity() =>
      visibleRoomActivity(db.roomsDao.watchRoomActivity(id));

  @override
  Stream<MessagePreview?> watchPreview() =>
      outgoingPreview(db, id, db.messagesDao.watchLastMessage(id));
  @override
  Future<bool> olderHistoryExhausted() => db.messagesDao.mamOlderExhausted(id);
  @override
  Future<void> setOlderHistoryExhausted(bool exhausted) =>
      db.messagesDao.setMamOlderExhausted(id, exhausted);
  @override
  Future<int?> loadHistory() async {
    final group = (await db.conversationsDao.getChat(id))?.isGroup ?? false;
    return xmpp.archive?.fetchHistory(JID.fromString(id), group: group);
  }

  @override
  Future<HistoryPage?> loadOlder({
    required DateTime end,
    String? beforeId,
  }) async {
    final group = (await db.conversationsDao.getChat(id))?.isGroup ?? false;
    return xmpp.archive?.fetchOlderHistory(
      JID.fromString(id),
      group: group,
      end: end,
      beforeId: beforeId,
    );
  }

  @override
  Future<PreviewAccess> previewAccess(
    ChatMessage message, {
    PreviewResource resource = PreviewResource.attachment,
  }) async {
    if (message.conversationId != id ||
        message.retracted ||
        xmpp.blockedJids.contains(id) ||
        await db.contactsDao.isBlocked(id)) {
      return PreviewAccess.denied;
    }
    final chat = await db.conversationsDao.getChat(id);
    if (chat == null) return PreviewAccess.denied;
    if (!message.incoming && resource.allowsOwn(group: chat.isGroup)) {
      return PreviewAccess.automatic;
    }
    if (chat.isGroup) {
      return xmpp.allowsRoomPreviews(id)
          ? PreviewAccess.automatic
          : PreviewAccess.manual;
    }
    if (message.incoming &&
        JID.fromString(message.sender).toBare().toString() != id) {
      return PreviewAccess.denied;
    }
    final known =
        id == xmpp.myJid || await db.contactsDao.rosterEntry(id) != null;
    return known ? PreviewAccess.automatic : PreviewAccess.manual;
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
    await XmppMessageStore(db)
        .attachDownload(int.parse(message.id), file.path, facts: file.facts);
  }
}
