// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Message domain rules: inbound store, retraction, correction, pending merge.

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;

import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/chat/forwarding.dart' show SentForward;
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans_apply.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';

/// Only fresh incoming deliveries increment unread counts. An outgoing copy
/// can instead move the local read boundary, without sending a read marker.
enum InboundResult { silent, incoming, highlighted, read }

/// Domain rules for chat messages. Persistence stays on [AccountDatabase].
class XmppMessageStore {
  XmppMessageStore(this._db, {FingerprintTrustStore? trust})
    : _trust = trust ?? FingerprintTrustStore(_db);

  final FingerprintTrustStore _trust;

  final AccountDatabase _db;

  AccountDatabase get db => _db;

  /// Discovering a chat via roster, bookmarks or incoming messages does not
  /// mean that the user read it at login. Only initialise a *new* row; an
  /// existing read boundary, even in an empty chat, is authoritative.
  Future<void> syncChat(
    String jid, {
    String? title,
    bool? isGroup,
    String? mucNick,
  }) => _db.transaction(() async {
    final fresh = await _db.conversationsDao.getChat(jid) == null;
    await _db.conversationsDao.upsertChat(
      jid,
      title: title,
      isGroup: isGroup,
      mucNick: mucNick,
    );
    if (fresh) {
      await (_db.update(_db.chats)..where((c) => c.jid.equals(jid))).write(
        ChatsCompanion(
          lastReadAt: Value(chatActivityEpoch),
          lastReadId: const Value(0),
        ),
      );
    }
  });

  Future<String?> attachDownload(int id, String path, {MediaFacts? facts}) =>
      _db.downloadsDao.attach(mediaStore, path, () async {
        final message = await _db.messagesDao.messageById(id);
        return message == null || message.retracted
            ? null
            : message.downloadKey;
      }, facts: facts);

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
    RoomRecipient? privateSender,
    bool Function(Message target)? authorize,
  }) => _db.transaction(() async {
    final row = roomIdOnly
        ? await _db.messagesDao.messageWithRoomId(chatJid, targetId)
        : await _db.messagesDao.messageAddressedInChat(chatJid, targetId);
    if (row == null || (author != null && !_owns(row, author))) return false;
    if (roomIdOnly && !row.publicRoomMessage) return false;
    if (author != null && !_matchesPrivateSender(row, privateSender)) {
      return false;
    }
    if (authorize != null && !authorize(row)) return false;
    // A replay may supply missing moderation details, but cannot replace
    // existing attribution or change the original retraction timestamp.
    final nick = row.retractedBy.isEmpty ? by ?? '' : '';
    final why = row.retractedReason.isEmpty ? reason?.trim() ?? '' : '';
    if (row.retracted && nick.isEmpty && why.isEmpty) return false;
    await _db.messagesDao.updateMessageRow(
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
    if (!row.retracted) {
      await _db.translationsDao.invalidateMessageTranslations(row);
    }
    return true;
  });

  // Direct peers can change devices. Room nicks identify distinct occupants.
  bool _owns(Message row, String author) => !row.incoming
      ? author == 'me'
      : author != 'me' &&
            (row.sender == author ||
                (author == row.chatJid &&
                    row.sender.split('/').first == author));

  bool _matchesPrivateSender(Message row, RoomRecipient? sender) =>
      sender == null
      ? row.privateRecipient == null
      : sender.verified && row.privateRecipient == sender;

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
    RoomRecipient? privateSender,
  }) => _db.transaction(() async {
    if (targetId.isEmpty) return;
    final now = correctedAt ?? DateTime.now();
    final row = await _db.messagesDao.messageWithStanzaId(chatJid, targetId);
    if (row != null) {
      if (row.retracted ||
          !_matchesPrivateSender(row, privateSender) ||
          !_owns(row, author) ||
          !_canEdit(row.encMode, encMode) ||
          (row.editedAt?.isAfter(now) ?? false)) {
        return;
      }
      await _db.messagesDao.updateMessageRow(
        row.id,
        MessagesCompanion(
          body: Value(body),
          editedAt: Value(now),
          encMode: Value(encMode),
        ),
      );
      await _db.translationsDao.invalidateMessageTranslations(row);
      return;
    }
    // Pending edits are keyed by author, not a stable room occupant.
    if (privateSender != null) return;
    final prior = await _db.messagesDao.pendingCorrection(
      chatJid,
      targetId,
      author: author,
    );
    if (prior != null && prior.correctedAt.isAfter(now)) return;
    await _db.messagesDao.upsertPendingCorrection(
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
    return _db.messagesDao.setReactions(
      chatJid: chatJid,
      targetId: update.targetId,
      reactor: update.reactor,
      emojis: update.emojis,
      at: at,
    );
  }

  Future<void> storeForward(String chatJid, SentForward message) =>
      insertMessage(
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
          timestamp: Value(DateTime.now()),
          encMode: Value(EncModeToken.forOutgoing(message.track).wire),
          sendStatus: const Value(MessageSendStatus.send),
        ),
      );

  /// Inserts [message], applying any held pending correction first.
  Future<void> insertMessage(
    MessagesCompanion message, {
    RoomRecipient? privateRecipient,
    OutgoingJob? expected,
    String? submittedDraft,
    String localPath = '',
    MediaFacts? facts,
  }) => _db.transaction(() async {
    final chat = message.chatJid.value;
    final group = (await _db.conversationsDao.getChat(chat))?.isGroup == true;
    if (privateRecipient != null && (!group || privateRecipient.room != chat)) {
      throw RoomSendFailure.recipient;
    }
    await _insertMessage(
      message.copyWith(
        mucRoute: Value(
          privateRecipient?.encode() ?? (group ? publicRoomRoute : ''),
        ),
      ),
      localPath: localPath,
      facts: facts,
    );
    if (!message.incoming.value && message.stanzaId.present) {
      await _db.outboxDao.handoff(
        chat,
        message.stanzaId.value,
        expected: expected,
      );
    }
    if (submittedDraft != null) {
      await _db.draftsDao.clearSentDraft(
        message.chatJid.value,
        submittedDraft,
        route: privateRecipient?.encode(),
      );
    }
  });

  Future<int> _insertMessage(
    MessagesCompanion message, {
    String? inboundAuthor,
    String localPath = '',
    MediaFacts? facts,
  }) async {
    final targetId = message.stanzaId.present ? message.stanzaId.value : '';
    final id = await _db.messagesDao.insertMessageRow(
      message,
      localPath: localPath,
      facts: facts,
    );
    if (targetId.isNotEmpty &&
        (!message.mucRoute.present ||
            message.mucRoute.value.isEmpty ||
            message.mucRoute.value == publicRoomRoute)) {
      final chat = message.chatJid.value;
      final author =
          inboundAuthor ??
          (!message.incoming.value
              ? 'me'
              : (await _db.conversationsDao.getChat(chat))?.isGroup == true
              ? message.sender.value
              : chat);
      final pending = await _db.messagesDao.pendingCorrection(
        chat,
        targetId,
        author: author,
      );
      if (pending != null) {
        await _db.messagesDao.clearPendingCorrection(chat, targetId, author);
        if (!(message.retracted.present && message.retracted.value) &&
            _canEdit(
              message.encMode.present ? message.encMode.value : 'NO',
              pending.encMode,
            )) {
          await _db.messagesDao.updateMessageRow(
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
    await _db.conversationsDao.bumpChatActivityIfNewer(
      message.chatJid.value,
      ts,
    );
    return id;
  }

  /// Writes one inbound message into the store.
  ///
  /// Returns the notification disposition after deduplication.
  Future<InboundResult> storeInbound(
    InboundMessage msg, {
    String? ownBare,
    String? senderAffiliation,
  }) async {
    if (!msg.validFor(ownBare)) return InboundResult.silent;
    final ownCopy = msg.isOwnCopy(ownBare);
    final chatJid = msg.chatJidFor(ownBare);
    final isGroupchat = msg.type == 'groupchat';
    final chat = await _db.conversationsDao.getChat(chatJid);
    final isGroup = isGroupchat || chat?.isGroup == true;
    final privateMessage = isGroup && msg.type == 'chat';
    final RoomRecipient? counterpart = privateMessage
        ? (
            room: chatJid,
            nick: (ownCopy ? msg.to! : msg.from).resource,
            identity: ownCopy ? '' : msg.privateIdentity,
          )
        : null;
    final reaction = msg.reactions;
    if (reaction != null) {
      if (privateMessage) return InboundResult.silent;
      if (!msg.authenticated && !_isOwnAccountEvent(msg, ownBare)) {
        final target = isGroupchat
            ? await _db.messagesDao.messageWithRoomId(
                chatJid,
                reaction.targetId,
              )
            : await _db.messagesDao.messageWithStanzaId(
                chatJid,
                reaction.targetId,
              );
        if (target != null && isPqProtectedWire(target.encMode)) {
          return InboundResult.silent;
        }
      }
      await storeReaction(chatJid, reaction, at: msg.archiveTimestamp);
      return InboundResult.silent;
    }
    final sender = msg.from.toString();
    if (chat == null || (isGroupchat && !chat.isGroup)) {
      await syncChat(chatJid, isGroup: isGroupchat ? true : null);
    }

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

    final stamp = msg.archiveTimestamp ?? DateTime.now();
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
        privateSender: counterpart,
        at: stamp,
        by: msg.moderatedBy,
        reason: msg.moderationReason,
        authorize: (target) =>
            _networkRetractionAllowed(msg, target, roomNotice: roomNotice),
      );
      return InboundResult.silent;
    }
    try {
      final cutoff = (await loadAutomaticMessageDeletion(globalDatabase))
          .cutoffAt();
      if (cutoff != null && stamp.isBefore(cutoff)) return InboundResult.silent;
    } catch (_) {}
    if (msg.corrects != null) {
      if (!roomNotice && msg.body.isNotEmpty) {
        await applyCorrection(
          chatJid: chatJid,
          targetId: msg.corrects!,
          body: msg.body,
          author: author,
          privateSender: counterpart,
          correctedAt: stamp,
          encMode: await _encWireForInbound(msg, fromMe: fromMe),
        );
      }
      return InboundResult.silent;
    }

    final storedId = msg.storageId;

    // A reflected note acknowledges an existing local send, whether it came
    // live, via either carbon wrapper or through history. Without that row,
    // keep the note from another device as received (but never answer it).
    if (msg.selfAddressed(ownBare) &&
        !isGroup &&
        storedId.isNotEmpty &&
        !msg.retractionTombstone) {
      final row = await _db.messagesDao.messageWithStanzaId(chatJid, storedId);
      if (row != null && !row.incoming && row.mucRoute.isEmpty) {
        await _db.messagesDao.markDelivered(chatJid, storedId);
        await _keepTranslations(chatJid, msg);
        return InboundResult.silent;
      }
    }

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
        await _db.messagesDao.setRoomStanzaId(
          chatJid,
          key,
          roomId,
          sender: fromMe ? 'me' : sender,
        );
      }
    }

    if (ownMuc && !msg.retractionTombstone && storedId.isNotEmpty) {
      // The outgoing lookup also matches private messages in this room. A
      // public reflection must never acknowledge a PM with a colliding id.
      final row = await _db.messagesDao.messageWithStanzaId(chatJid, storedId);
      if (row != null &&
          !row.incoming &&
          row.publicRoomMessage &&
          (roomId == null || row.roomStanzaId == roomId) &&
          await _db.messagesDao.markDelivered(chatJid, storedId) > 0) {
        await _keepTranslations(chatJid, msg);
        return InboundResult.silent;
      }
    }

    final stanzaId = msg.stanzaId ?? '';
    if (msg.retractionTombstone) {
      final target = isGroupchat ? roomId : storedId;
      if (target != null && target.isNotEmpty) {
        final existing = isGroupchat
            ? await _db.messagesDao.messageWithRoomId(chatJid, target)
            : await _db.messagesDao.messageWithStanzaId(chatJid, target);
        if (existing != null) {
          await markRetracted(
            chatJid,
            target,
            author: roomNotice ? null : author,
            roomIdOnly: isGroupchat,
            privateSender: counterpart,
            at: msg.retractedStamp,
            by: msg.moderatedBy,
            reason: msg.moderationReason,
            authorize: (row) =>
                _networkRetractionAllowed(msg, row, roomNotice: roomNotice),
          );
          return InboundResult.silent;
        }
      }
    }
    final mentionsMe =
        !fromMe &&
        isGroup &&
        msg.encryptionError == null &&
        (privateMessage ||
            bodyHighlightsNick(
              msg.body,
              highlightNamesFor(nickname: chat?.mucNick, meJid: ownBare),
            ));

    final historyOnly =
        msg.retractionTombstone ||
        (msg.fromArchive && !msg.catchUp) ||
        (!msg.fromArchive && isGroupchat && msg.archiveTimestamp != null);

    final encMode = msg.encryptionError != null
        ? EncModeToken.failed(msg.track).wire
        : await _encWireForInbound(msg, fromMe: fromMe);
    // A repaired row receives only the opened content, never the replay's
    // timestamp, receipt flags, delivery state or other local bookkeeping.
    final content = MessagesCompanion(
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
      encMode: Value(encMode),
      mediaUrl: Value(msg.encryptionError != null ? '' : msg.mediaUrl),
      mediaMime: Value(msg.mediaMime),
      mediaName: Value(msg.mediaName),
    );
    final message = content.copyWith(
      chatJid: Value(chatJid),
      sender: Value(fromMe ? 'me' : sender),
      stanzaId: Value(storedId),
      roomStanzaId: Value(isGroupchat ? msg.roomStanzaId ?? '' : ''),
      mucRoute: Value(
        counterpart?.encode() ?? (isGroupchat ? publicRoomRoute : ''),
      ),
      retracted: Value(msg.retractionTombstone),
      retractedAt: Value(msg.retractedStamp),
      retractedBy: Value(msg.moderatedBy ?? ''),
      retractedReason: Value(msg.moderationReason ?? ''),
      timestamp: Value(stamp),
      incoming: Value(!fromMe),
      silentHistory: Value(historyOnly),
      sendStatus: Value(
        fromMe
            ? (ownMuc ? MessageSendStatus.sendReceived : MessageSendStatus.send)
            : MessageSendStatus.received,
      ),
      markable: Value(msg.markable && !privateMessage),
      mentionsMe: Value(mentionsMe),
    );
    // Two deliveries may interleave at any await. Check and insert together.
    final result = await _db.transaction(() async {
      final duplicate = await _existingCopy(
        chatJid,
        {storedId, stanzaId}..remove(''),
        incoming: !fromMe,
        roomSender: isGroupchat ? message.sender.value : null,
        roomId: isGroupchat ? roomId : null,
        counterpart: counterpart,
      );
      if (duplicate != null) {
        // MAM and offline delivery can race. Only repair direct chats:
        // room/nick is reusable and cannot identify a prior occupant or PM.
        if (duplicate.stanzaId == storedId &&
            msg.decrypted &&
            !fromMe &&
            !isGroup &&
            !isGroupchat &&
            !msg.retractionTombstone) {
          await _repairFailedDelivery(chatJid, msg, content);
        }
        if (duplicate.silentHistory &&
            !historyOnly &&
            !fromMe &&
            !duplicate.retracted &&
            duplicate.stanzaId == storedId) {
          await _db.messagesDao.updateMessageRow(
            duplicate.id,
            const MessagesCompanion(silentHistory: Value(false)),
          );
          final current = await _db.conversationsDao.getChat(chatJid);
          if (current != null &&
              !current.covers(duplicate.timestamp, duplicate.id)) {
            return duplicate.mentionsMe
                ? InboundResult.highlighted
                : InboundResult.incoming;
          }
        }
        return InboundResult.silent;
      }
      final rowId = await _insertMessage(message, inboundAuthor: author);
      for (final parentId in {storedId, roomId}) {
        if (parentId == null || parentId.isEmpty) continue;
        await flushPendingPeerTrans(
          db: _db,
          chatJid: chatJid,
          parentId: parentId,
        );
      }
      if (historyOnly) {
        return InboundResult.silent;
      }
      if (fromMe) {
        if ((!ownCopy && !msg.catchUp) || msg.encryptionError != null) {
          return InboundResult.silent;
        }
        final current = await _db.conversationsDao.getChat(chatJid);
        if (current == null || current.covers(stamp, rowId)) {
          return InboundResult.silent;
        }
        await _db.conversationsDao.markChatRead(
          chatJid,
          at: stamp,
          throughId: rowId,
        );
        return InboundResult.read;
      }
      return mentionsMe ? InboundResult.highlighted : InboundResult.incoming;
    });
    await _keepTranslations(chatJid, msg);
    return result;
  }

  /// IDs are not conversation-wide: a peer can reuse our id, as can two
  /// different occupants. Never upgrade a stored private route from a replay.
  Future<Message?> _existingCopy(
    String chat,
    Set<String> ids, {
    required bool incoming,
    required String? roomSender,
    required String? roomId,
    required RoomRecipient? counterpart,
  }) async {
    if (ids.isEmpty && (roomId == null || roomId.isEmpty)) return null;
    final rows =
        await (_db.select(_db.messages)..where((m) {
              var match = m.stanzaId.isIn(ids);
              if (roomId != null && roomId.isNotEmpty) {
                match = match | m.roomStanzaId.equals(roomId);
              }
              return m.chatJid.equals(chat) &
                  m.incoming.equals(incoming) &
                  match;
            }))
            .get();
    for (final row in rows) {
      if (roomSender != null) {
        if (!row.publicRoomMessage || row.sender != roomSender) continue;
        if (roomId != null &&
            row.roomStanzaId.isNotEmpty &&
            row.roomStanzaId != roomId) {
          continue;
        }
      } else if (counterpart != null) {
        final other = row.privateRecipient;
        if (other == null ||
            other.nick != counterpart.nick ||
            (other.verified && counterpart.verified && other != counterpart)) {
          continue;
        }
      } else if (row.mucRoute.isNotEmpty) {
        continue;
      }
      return row;
    }
    return null;
  }

  Future<void> _repairFailedDelivery(
    String chatJid,
    InboundMessage msg,
    MessagesCompanion content,
  ) async {
    final track = msg.track;
    if (msg.encryptionError != null || track == null || track == Track.none) {
      return;
    }
    // The unique lookup also rejects ambiguous IDs in imported histories.
    final row = await _db.messagesDao.messageWithStanzaId(
      chatJid,
      msg.storageId,
    );
    if (row == null ||
        !row.incoming ||
        row.sender != msg.from.toString() ||
        row.roomStanzaId.isNotEmpty ||
        row.retracted ||
        row.editedAt != null ||
        row.encMode != EncModeToken.failed(track).wire) {
      return;
    }
    await _db.messagesDao.updateMessageRow(row.id, content);
  }

  /// Stores every translation carried on [msg], including ones on our own
  /// messages. A locally kept original is left in place.
  Future<void> _keepTranslations(String chatJid, InboundMessage msg) async {
    final storedId = msg.storageId;
    if (storedId.isEmpty || msg.translations.isEmpty) return;
    await _db.transaction(() async {
      final row = await _db.messagesDao.messageWithStanzaId(chatJid, storedId);
      if (row == null || row.editedAt != null || row.retracted) return;
      await _db.translationsDao.upsertInboundTranslations(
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

  /// Gajim: own encrypted rows are VERIFIED; peer rows snapshot sender
  /// trust at receive time and are never rewritten when trust later changes.
  Future<String> _encWireForInbound(
    InboundMessage msg, {
    required bool fromMe,
  }) async {
    final track = msg.track ?? Track.none;
    if (track == Track.none) return EncModeToken.none.wire;
    if (fromMe) return EncModeToken.forOutgoing(track).wire;
    final sender = msg.decryptedSender;
    final trust = !msg.decrypted || sender == null
        ? null
        : await _trust.receivedTrust(
            sender.jid,
            sender.deviceId,
            sender.fingerprint,
            omemo2: track == Track.pqOmemo,
          );
    return EncModeToken.of(track, trust: trust).wire;
  }

  /// Whether a network retraction may rewrite [target].
  ///
  /// An encrypted original needs evidence binding the retraction to the
  /// original sender's device/fingerprint. The stored row keeps only the
  /// track and trust summary, not that fingerprint, so a protected network
  /// retraction is refused conservatively until that data exists, including a
  /// retraction forwarded as our own carbon/archive or identified only by our
  /// current room nickname. Local operations call [markRetracted] directly;
  /// an authenticated XEP-0425 moderation from the room remains allowed.
  bool _networkRetractionAllowed(
    InboundMessage message,
    Message target, {
    required bool roomNotice,
  }) {
    if (roomNotice && message.moderated) return true;
    return target.encMode == Track.none.stored;
  }
}

/// Direct own-account state sync. Group reactions need an authenticated SCE
/// envelope: the sender's current room nickname is not proof that a historical
/// or cross-device reaction came from this account.
bool _isOwnAccountEvent(InboundMessage msg, String? ownBare) =>
    ownBare != null &&
    msg.from.toBare().toString().toLowerCase() == ownBare.toLowerCase();

bool _isOwnMucReflection(InboundMessage msg, String? mucNick) {
  if (msg.type != 'groupchat') return false;
  final nick = mucNick?.trim() ?? '';
  if (nick.isEmpty) return false;
  return msg.from.resource == nick;
}
