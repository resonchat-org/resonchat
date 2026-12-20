// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Message domain rules: inbound store, retraction, correction, pending merge.

import 'package:drift/drift.dart' show Value;

import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans_apply.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';

/// Only a newly stored live incoming message can increment unread counts.
enum InboundResult { silent, incoming, highlighted }

/// Domain rules for chat messages. Persistence stays on [AppDatabase].
class XmppMessageStore {
  XmppMessageStore(this._db);

  final AppDatabase _db;

  AppDatabase get db => _db;

  /// Marks the message addressed by [targetId] as retracted for everyone.
  ///
  /// Returns false when no such message is held, which is not an error: a
  /// retraction for a message that arrived out of order, or for one we never
  /// had, has to be a no-op rather than a failure.
  Future<bool> markRetracted(
    String chatJid,
    String targetId, {
    DateTime? at,
    String? by,
    String? reason,
  }) => _db.transaction(() async {
    final row = await _db.messageAddressedInChat(chatJid, targetId);
    if (row == null) return false;
    // A replay may supply missing moderation details, but cannot replace
    // existing attribution or change the original retraction timestamp.
    final nick = row.retractedBy.isEmpty ? by ?? '' : '';
    final why = row.retractedReason.isEmpty ? reason?.trim() ?? '' : '';
    if (row.retracted && nick.isEmpty && why.isEmpty) return false;
    await _db.updateMessageRow(
      row.id,
      MessagesCompanion(
        retracted: const Value(true),
        retractedAt: row.retracted
            ? const Value.absent()
            : Value(at ?? DateTime.now()),
        retractedBy: nick.isEmpty ? const Value.absent() : Value(nick),
        retractedReason: why.isEmpty ? const Value.absent() : Value(why),
      ),
    );
    if (!row.retracted) await _db.deleteTranslations(row.chatJid, row.stanzaId);
    return true;
  });

  Future<bool> messageAddressedBy(String chatJid, String targetId) =>
      _db.messageAddressedBy(chatJid, targetId);

  /// Applies a correction (XEP-0308) to the message addressed by [targetId],
  /// holding it when the original was never seen.
  Future<void> applyCorrection({
    required String chatJid,
    required String targetId,
    required String body,
    required String encMode,
  }) => _db.transaction(() async {
    if (targetId.isEmpty) return;
    final now = DateTime.now();
    final row = await _db.messageWithStanzaId(chatJid, targetId);
    if (row != null) {
      await _db.updateMessageRow(
        row.id,
        MessagesCompanion(
          body: Value(body),
          editedAt: Value(now),
          retracted: const Value(false),
        ),
      );
      await _db.deleteTranslations(row.chatJid, row.stanzaId);
      return;
    }
    await _db.upsertPendingCorrection(
      chatJid: chatJid,
      targetId: targetId,
      body: body,
      encMode: encMode,
      correctedAt: now,
    );
  });

  /// Stores one reaction broadcast, replacing that reactor's previous set.
  Future<void> storeReaction(String chatJid, ReactionUpdate update) {
    return _db.setReactions(
      chatJid: chatJid,
      targetId: update.targetId,
      reactor: update.reactor,
      emojis: update.emojis,
    );
  }

  /// Inserts [message], applying any held pending correction first.
  Future<void> insertMessage(
    MessagesCompanion message, {
    String? privateRecipient,
  }) => _db.transaction(() async {
    await _insertMessage(message);
    if (privateRecipient != null) {
      await _db.setMetaValue('pm:${message.stanzaId.value}', privateRecipient);
    }
  });

  Future<void> _insertMessage(MessagesCompanion message) async {
    final targetId = message.stanzaId.present ? message.stanzaId.value : '';
    PendingCorrection? pending;
    if (targetId.isNotEmpty) {
      pending = await _db.pendingCorrection(message.chatJid.value, targetId);
    }
    final id = await _db.insertMessageRow(message);
    if (pending != null) {
      await _db.updateMessageRow(
        id,
        MessagesCompanion(
          body: Value(pending.body),
          editedAt: Value(pending.correctedAt),
          encMode: Value(pending.encMode),
          retracted: const Value(false),
        ),
      );
      await _db.clearPendingCorrection(message.chatJid.value, targetId);
    }
    final ts = message.timestamp.present
        ? message.timestamp.value
        : DateTime.now();
    await _db.bumpChatActivityIfNewer(message.chatJid.value, ts);
  }

  /// Replaces the content of the message addressed by [targetId].
  Future<void> correctMessage({
    required String chatJid,
    required String targetId,
    required String body,
    required Track track,
  }) {
    return applyCorrection(
      chatJid: chatJid,
      targetId: targetId,
      body: body,
      encMode: EncModeToken.forOutgoing(track).wire,
    );
  }

  /// Writes one inbound message into the store.
  ///
  /// Returns the notification disposition after deduplication.
  Future<InboundResult> storeInbound(
    InboundMessage msg, {
    String? ownBare,
    String? senderAffiliation,
  }) async {
    final ownArchive =
        msg.fromArchive && msg.from.toBare().toString() == ownBare;
    if (ownArchive && msg.to == null) return InboundResult.silent;
    final chatJid = msg.chatJidFor(ownBare);
    final reaction = msg.reactions;
    if (reaction != null) {
      await storeReaction(chatJid, reaction);
      return InboundResult.silent;
    }
    final sender = msg.from.toString();
    final isGroupchat = msg.type == 'groupchat';
    await _db.upsertChat(chatJid, isGroup: isGroupchat ? true : null);

    // Peertrans before carbons/retracts: a carbon of a peertrans must merge
    // under the parent, not land as (or skip past) a normal translation row.
    final peerTrans = msg.peerTrans;
    if (peerTrans != null) {
      await _consumePeerTrans(
        chatJid: chatJid,
        msg: msg,
        data: peerTrans,
        senderAffiliation: senderAffiliation,
      );
      return InboundResult.silent;
    }

    if (msg.isCarbonCopy) {
      await _keepTranslations(chatJid, msg);
      return InboundResult.silent;
    }

    if (msg.retracts != null) {
      await markRetracted(
        chatJid,
        msg.retracts!,
        by: msg.moderatedBy,
        reason: msg.moderationReason,
      );
      return InboundResult.silent;
    }

    if (msg.corrects != null) {
      await correctMessage(
        chatJid: chatJid,
        targetId: msg.corrects!,
        body: msg.body,
        track: msg.track ?? Track.none,
      );
      return InboundResult.silent;
    }

    final stamp = msg.archiveTimestamp ?? DateTime.now();
    try {
      final cutoff = (await loadAutomaticMessageDeletion(appPrefs)).cutoffAt();
      if (cutoff != null && stamp.isBefore(cutoff)) return InboundResult.silent;
    } catch (_) {}

    final chat = await _db.getChat(chatJid);
    final isGroup = chat?.isGroup ?? isGroupchat;
    final ownMuc = _isOwnMucReflection(msg, chat?.mucNick);
    final storedId = msg.storageId;

    final roomId = msg.roomStanzaId;
    if (isGroupchat && roomId != null && roomId.isNotEmpty) {
      final keys = <String>{
        if ((msg.originId ?? '').isNotEmpty) msg.originId!,
        if ((msg.stanzaId ?? '').isNotEmpty) msg.stanzaId!,
      };
      for (final key in keys) {
        await _db.setRoomStanzaId(chatJid, key, roomId);
      }
    }

    if (ownMuc && storedId.isNotEmpty) {
      if (await _db.markDelivered(chatJid, storedId) > 0) {
        await _keepTranslations(chatJid, msg);
        return InboundResult.silent;
      }
    }

    final stanzaId = msg.stanzaId ?? '';
    if (msg.retractionTombstone) {
      final targets = <String>[
        if (roomId != null && roomId.isNotEmpty) roomId,
        if (storedId.isNotEmpty) storedId,
        if (stanzaId.isNotEmpty && stanzaId != storedId) stanzaId,
      ];
      var matched = false;
      for (final id in targets) {
        if (await markRetracted(
          chatJid,
          id,
          at: msg.retractedStamp,
          by: msg.moderatedBy,
          reason: msg.moderationReason,
        )) {
          matched = true;
        } else if (await messageAddressedBy(chatJid, id)) {
          matched = true;
        }
      }
      if (matched) return InboundResult.silent;
    }
    final fromMe = ownArchive || ownMuc;
    final privateMessage =
        isGroup && msg.type == 'chat' && msg.from.resource.isNotEmpty;
    final mentionsMe =
        !fromMe &&
        isGroup &&
        msg.encryptionError == null &&
        (privateMessage ||
            bodyHighlightsNick(
              msg.body,
              highlightNamesFor(nickname: chat?.mucNick, meJid: ownBare),
            ));

    final encMode = msg.encryptionError != null
        ? EncModeToken.error.wire
        : await _encWireForInbound(msg, fromMe: fromMe);
    final message = MessagesCompanion(
      chatJid: Value(chatJid),
      sender: Value(fromMe ? 'me' : sender),
      stanzaId: Value(storedId),
      roomStanzaId: Value(msg.roomStanzaId ?? ''),
      retracted: Value(msg.retractionTombstone),
      retractedAt: Value(msg.retractedStamp),
      retractedBy: Value(msg.moderatedBy ?? ''),
      retractedReason: Value(msg.moderationReason ?? ''),
      replyTo: Value(msg.reply?.targetId ?? ''),
      replyBody: Value(msg.reply?.body ?? ''),
      replyAuthor: Value(
        isGroupchat && msg.from.resource.isNotEmpty
            ? msg.from.resource
            : msg.from.toBare().toString(),
      ),
      threadId: Value(msg.thread?.id ?? ''),
      threadParent: Value(msg.thread?.parent ?? ''),
      forwardFromJid: Value(msg.forward?.fromJid ?? ''),
      forwardAuthor: Value(msg.forward?.author ?? ''),
      forwardBody: Value(msg.forward?.body ?? ''),
      forwardOriginId: Value(msg.forward?.originId ?? ''),
      forwardStamp: Value(msg.forward?.stamp),
      body: Value(msg.encryptionError != null ? '' : msg.body),
      timestamp: Value(msg.archiveTimestamp ?? DateTime.now()),
      encMode: Value(encMode),
      incoming: Value(!fromMe),
      sendStatus: Value(
        fromMe
            ? (ownMuc ? MessageSendStatus.sendReceived : MessageSendStatus.send)
            : MessageSendStatus.received,
      ),
      markable: Value(msg.markable),
      mediaUrl: Value(msg.encryptionError != null ? '' : msg.mediaUrl),
      mediaMime: Value(msg.mediaMime),
      mediaName: Value(msg.mediaName),
      mentionsMe: Value(mentionsMe),
    );
    // Two deliveries may interleave at any await. Check and insert in one
    // transaction, without holding it during preference or trust lookups.
    final inserted = await _db.transaction(() async {
      for (final id in {storedId, stanzaId}) {
        if (await _db.findByStanzaId(chatJid, id) != null) return false;
      }
      await _insertMessage(message);
      return true;
    });
    await _keepTranslations(chatJid, msg);
    if (!inserted) return InboundResult.silent;
    // Flush peertrans that arrived before this parent.
    if (storedId.isNotEmpty) {
      await flushPendingPeerTrans(
        db: _db,
        chatJid: chatJid,
        parentId: storedId,
        parentEncMode: encMode,
      );
    }
    final flushRoomId = roomId ?? '';
    if (flushRoomId.isNotEmpty && flushRoomId != storedId) {
      await flushPendingPeerTrans(
        db: _db,
        chatJid: chatJid,
        parentId: flushRoomId,
        parentEncMode: encMode,
      );
    }
    if (fromMe || msg.fromArchive || msg.retractionTombstone) {
      return InboundResult.silent;
    }
    return mentionsMe ? InboundResult.highlighted : InboundResult.incoming;
  }

  Future<void> _consumePeerTrans({
    required String chatJid,
    required InboundMessage msg,
    required PeerTransData data,
    required String? senderAffiliation,
  }) async {
    final adminsOnly = await _db.peertransAdminsOnly();
    if (msg.corrects != null && msg.corrects!.isNotEmpty) {
      final stamp = msg.archiveTimestamp ?? DateTime.now();
      for (final body in data.bodies) {
        await applyPeerTransCorrection(
          db: _db,
          chatJid: chatJid,
          supplementId: msg.corrects!,
          newBody: body.text,
          priority: data.priority,
          lang: body.lang,
          timestamp: stamp,
          sourceLang: body.sourceLang ?? '',
          engine: body.engine ?? 'peertrans',
        );
      }
      return;
    }
    await applyInboundPeerTrans(
      db: _db,
      chatJid: chatJid,
      msg: msg,
      data: data,
      adminsOnly: adminsOnly,
      senderAffiliation: senderAffiliation,
      findParent: (parentId) => _db.messageAddressedInChat(chatJid, parentId),
    );
  }

  /// Stores every translation carried on [msg], including ones on our own
  /// messages. A locally kept original is left in place.
  Future<void> _keepTranslations(String chatJid, InboundMessage msg) {
    final storedId = msg.storageId;
    return _db.upsertInboundTranslations(
      chatJid: chatJid,
      stanzaId: storedId,
      keepLang: kLocalOriginalLang,
      rows: [
        for (final t in msg.translations)
          (
            lang: t.lang,
            body: t.text,
            sourceLang: t.sourceLang,
            engine: t.engine,
          ),
      ],
    );
  }

  /// Gajim: own encrypted rows are VERIFIED; peer rows snapshot aggregate
  /// trust at receive time and are never rewritten when trust later changes.
  Future<String> _encWireForInbound(
    InboundMessage msg, {
    required bool fromMe,
  }) async {
    final track = msg.track ?? Track.none;
    if (track == Track.none) return EncModeToken.none.wire;
    if (fromMe) return EncModeToken.forOutgoing(track).wire;
    final trust = await FingerprintTrustStore(_db).aggregateActiveTrust(
      msg.from.toBare().toString(),
      omemo2: track == Track.pq,
    );
    return EncModeToken.of(track, trust: trust).wire;
  }
}

bool _isOwnMucReflection(InboundMessage msg, String? mucNick) {
  if (msg.type != 'groupchat') return false;
  final nick = mucNick?.trim() ?? '';
  if (nick.isEmpty) return false;
  return msg.from.resource == nick;
}
