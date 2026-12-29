// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Message domain rules: inbound store, retraction, correction, pending merge.

import 'package:drift/drift.dart' show Value;

import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/chat/forwarding.dart' show SentForward;
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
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

  Future<String?> attachDownload(int id, String path) =>
      mediaStore.attachDownload(
        path,
        () => _db.transaction(() async {
          final message = await _db.messageById(id);
          if (message == null || message.retracted) return null;
          if (mediaStore.existsSync(message.localPath)) {
            return message.localPath;
          }
          await _db.setMessageLocalPath(id, path);
          return path;
        }),
      );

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
    String? author,
    bool roomIdOnly = false,
  }) => _db.transaction(() async {
    final row = roomIdOnly
        ? await _db.messageWithRoomId(chatJid, targetId)
        : await _db.messageAddressedInChat(chatJid, targetId);
    if (row == null || (author != null && !_owns(row, author))) return false;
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
    if (!row.retracted) await _db.invalidateMessageTranslations(row);
    return true;
  });

  // Direct peers can change devices. Room nicks identify distinct occupants.
  bool _owns(Message row, String author) => !row.incoming
      ? author == 'me'
      : author != 'me' &&
            (row.sender == author ||
                (author == row.chatJid &&
                    row.sender.split('/').first == author));

  bool _canEdit(String original, String replacement) {
    final track = EncModeToken.parse(original).track;
    return track == Track.none ||
        track == EncModeToken.parse(replacement).track;
  }

  /// Applies a correction (XEP-0308) to the message addressed by [targetId],
  /// holding it when the original was never seen.
  Future<void> applyCorrection({
    required String chatJid,
    required String targetId,
    required String body,
    required String encMode,
    String author = 'me',
    DateTime? correctedAt,
  }) => _db.transaction(() async {
    if (targetId.isEmpty) return;
    final now = correctedAt ?? DateTime.now();
    final row = await _db.messageWithStanzaId(chatJid, targetId);
    if (row != null) {
      if (row.retracted ||
          !_owns(row, author) ||
          !_canEdit(row.encMode, encMode) ||
          (row.editedAt?.isAfter(now) ?? false)) {
        return;
      }
      await _db.updateMessageRow(
        row.id,
        MessagesCompanion(
          body: Value(body),
          editedAt: Value(now),
          encMode: Value(encMode),
        ),
      );
      await _db.invalidateMessageTranslations(row);
      return;
    }
    final prior = await _db.pendingCorrection(
      chatJid,
      targetId,
      author: author,
    );
    if (prior != null && prior.correctedAt.isAfter(now)) return;
    await _db.upsertPendingCorrection(
      author: author,
      chatJid: chatJid,
      targetId: targetId,
      body: body,
      encMode: encMode,
      correctedAt: now,
    );
  });

  /// Stores one reaction broadcast, replacing that reactor's previous set.
  Future<void> storeReaction(
    String chatJid,
    ReactionUpdate update, {
    DateTime? at,
  }) {
    return _db.setReactions(
      chatJid: chatJid,
      targetId: update.targetId,
      reactor: update.reactor,
      emojis: update.emojis,
      at: at,
    );
  }

  Future<void> storeForwards(String chatJid, List<SentForward> sent) async {
    if (sent.isEmpty) return;
    final now = DateTime.now();
    await _db.transaction(() async {
      for (final (index, message) in sent.indexed) {
        await _insertMessage(
          MessagesCompanion.insert(
            chatJid: chatJid,
            sender: 'me',
            incoming: false,
            stanzaId: Value(message.stanzaId),
            body: message.body,
            forwardFromJid: Value(message.forwardFromJid),
            forwardAuthor: Value(message.forwardAuthor),
            forwardBody: Value(message.forwardBody),
            forwardOriginId: Value(message.forwardOriginId),
            forwardStamp: Value(message.forwardStamp),
            timestamp: Value(now.add(Duration(milliseconds: index))),
            encMode: Value(EncModeToken.forOutgoing(message.track).wire),
            sendStatus: const Value(MessageSendStatus.send),
          ),
        );
      }
    });
  }

  /// Inserts [message], applying any held pending correction first.
  Future<void> insertMessage(
    MessagesCompanion message, {
    String? privateRecipient,
    String? submittedDraft,
  }) => _db.transaction(() async {
    await _insertMessage(message);
    if (submittedDraft != null) {
      await _db.clearSentDraft(message.chatJid.value, submittedDraft);
    }
    if (privateRecipient != null) {
      await _db.setMetaValue('pm:${message.stanzaId.value}', privateRecipient);
    }
  });

  Future<void> _insertMessage(
    MessagesCompanion message, {
    String? inboundAuthor,
  }) async {
    final targetId = message.stanzaId.present ? message.stanzaId.value : '';
    final id = await _db.insertMessageRow(message);
    if (targetId.isNotEmpty) {
      final chat = message.chatJid.value;
      final author =
          inboundAuthor ??
          (!message.incoming.value
              ? 'me'
              : (await _db.getChat(chat))?.isGroup == true
              ? message.sender.value
              : chat);
      final pending = await _db.pendingCorrection(
        chat,
        targetId,
        author: author,
      );
      if (pending != null) {
        await _db.clearPendingCorrection(chat, targetId, author);
        if (!(message.retracted.present && message.retracted.value) &&
            _canEdit(
              message.encMode.present ? message.encMode.value : 'NO',
              pending.encMode,
            )) {
          await _db.updateMessageRow(
            id,
            MessagesCompanion(
              body: Value(pending.body),
              editedAt: Value(pending.correctedAt),
              encMode: Value(pending.encMode),
            ),
          );
        }
      }
    }
    final ts = message.timestamp.present
        ? message.timestamp.value
        : DateTime.now();
    await _db.bumpChatActivityIfNewer(message.chatJid.value, ts);
  }

  /// Writes one inbound message into the store.
  ///
  /// Returns the notification disposition after deduplication.
  Future<InboundResult> storeInbound(
    InboundMessage msg, {
    String? ownBare,
    String? senderAffiliation,
  }) async {
    final ownCopy =
        (msg.fromArchive || msg.isCarbonCopy) &&
        msg.from.toBare().toString() == ownBare;
    if (ownCopy && msg.to == null) return InboundResult.silent;
    final chatJid = msg.chatJidFor(ownBare);
    final reaction = msg.reactions;
    if (reaction != null) {
      await storeReaction(chatJid, reaction, at: msg.archiveTimestamp);
      return InboundResult.silent;
    }
    final sender = msg.from.toString();
    final isGroupchat = msg.type == 'groupchat';
    await _db.upsertChat(chatJid, isGroup: isGroupchat ? true : null);

    // Peertrans before carbons/retracts: a carbon of a peertrans must merge
    // under the parent, not land as (or skip past) a normal translation row.
    final peerTrans = msg.peerTrans;
    if (peerTrans != null) {
      await applyInboundPeerTrans(
        db: _db,
        chatJid: chatJid,
        msg: msg,
        data: peerTrans,
        senderAffiliation: senderAffiliation,
      );
      return InboundResult.silent;
    }

    // A mirrored action changes an existing row without adding a second bubble.
    final action = msg.retracts != null || msg.corrects != null;
    if (msg.isCarbonCopy && !action) {
      await _keepTranslations(chatJid, msg);
      return InboundResult.silent;
    }

    final stamp = msg.archiveTimestamp ?? DateTime.now();
    final chat = await _db.getChat(chatJid);
    final isGroup = chat?.isGroup ?? isGroupchat;
    final ownMuc = _isOwnMucReflection(msg, chat?.mucNick);
    final fromMe = ownCopy || ownMuc;
    final author = fromMe
        ? 'me'
        : isGroup
        ? sender
        : chatJid;
    final roomNotice = isGroupchat && msg.from.resource.isEmpty;
    if (action || msg.retractionTombstone) {
      if (msg.encryptionError != null ||
          (isGroup && !isGroupchat && msg.from.resource.isEmpty) ||
          (!roomNotice &&
              (msg.moderatedBy != null || msg.moderationReason != null))) {
        return InboundResult.silent;
      }
    }
    if (msg.retracts != null) {
      await markRetracted(
        chatJid,
        msg.retracts!,
        author: roomNotice ? null : author,
        roomIdOnly: isGroupchat,
        at: stamp,
        by: msg.moderatedBy,
        reason: msg.moderationReason,
      );
      return InboundResult.silent;
    }
    try {
      final cutoff = (await loadAutomaticMessageDeletion(appPrefs)).cutoffAt();
      if (cutoff != null && stamp.isBefore(cutoff)) return InboundResult.silent;
    } catch (_) {}
    if (msg.corrects != null) {
      if (!roomNotice && msg.body.isNotEmpty) {
        await applyCorrection(
          chatJid: chatJid,
          targetId: msg.corrects!,
          body: msg.body,
          author: author,
          correctedAt: stamp,
          encMode: await _encWireForInbound(msg, fromMe: fromMe),
        );
      }
      return InboundResult.silent;
    }

    final storedId = msg.storageId;

    final roomId = msg.roomStanzaId;
    if (isGroupchat &&
        !msg.retractionTombstone &&
        roomId != null &&
        roomId.isNotEmpty) {
      final keys = <String>{
        if ((msg.originId ?? '').isNotEmpty) msg.originId!,
        if ((msg.stanzaId ?? '').isNotEmpty) msg.stanzaId!,
      };
      for (final key in keys) {
        await _db.setRoomStanzaId(
          chatJid,
          key,
          roomId,
          sender: fromMe ? 'me' : sender,
        );
      }
    }

    if (ownMuc && !msg.retractionTombstone && storedId.isNotEmpty) {
      if (await _db.markDelivered(chatJid, storedId) > 0) {
        await _keepTranslations(chatJid, msg);
        return InboundResult.silent;
      }
    }

    final stanzaId = msg.stanzaId ?? '';
    if (msg.retractionTombstone) {
      final target = isGroupchat ? roomId : storedId;
      if (target != null && target.isNotEmpty) {
        final existing = isGroupchat
            ? await _db.messageWithRoomId(chatJid, target)
            : await _db.messageWithStanzaId(chatJid, target);
        if (existing != null) {
          await markRetracted(
            chatJid,
            target,
            author: roomNotice ? null : author,
            roomIdOnly: isGroupchat,
            at: msg.retractedStamp,
            by: msg.moderatedBy,
            reason: msg.moderationReason,
          );
          return InboundResult.silent;
        }
      }
    }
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
        ? EncModeToken.failed(msg.track).wire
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
      timestamp: Value(stamp),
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
      await _insertMessage(message, inboundAuthor: author);
      for (final parentId in {storedId, roomId}) {
        if (parentId == null || parentId.isEmpty) continue;
        await flushPendingPeerTrans(
          db: _db,
          chatJid: chatJid,
          parentId: parentId,
        );
      }
      return true;
    });
    await _keepTranslations(chatJid, msg);
    if (!inserted) return InboundResult.silent;
    if (fromMe ||
        msg.fromArchive ||
        (isGroupchat && msg.archiveTimestamp != null) ||
        msg.retractionTombstone) {
      return InboundResult.silent;
    }
    return mentionsMe ? InboundResult.highlighted : InboundResult.incoming;
  }

  /// Stores every translation carried on [msg], including ones on our own
  /// messages. A locally kept original is left in place.
  Future<void> _keepTranslations(String chatJid, InboundMessage msg) async {
    final storedId = msg.storageId;
    if (storedId.isEmpty || msg.translations.isEmpty) return;
    await _db.transaction(() async {
      final row = await _db.messageWithStanzaId(chatJid, storedId);
      if (row != null && (row.editedAt != null || row.retracted)) return;
      await _db.upsertInboundTranslations(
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
    });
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
      omemo2: track == Track.pqOmemo,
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
