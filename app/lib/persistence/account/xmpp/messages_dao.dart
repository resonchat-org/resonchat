// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';

typedef IndexedMessage = ({Message message, String path});

typedef MessageDeletion = ({int count, List<String> paths});

/// One RFC 6121 thread summary for profile "recent threads" lists.
class RecentMessageThread {
  const RecentMessageThread({
    required this.threadId,
    required this.threadParent,
    required this.preview,
    required this.lastTime,
  });

  final String threadId;
  final String threadParent;
  final String preview;
  final DateTime lastTime;
}

class MessagesDao extends DatabaseAccessor<AccountDatabase> {
  MessagesDao(super.db);

  static const _archiveId = 'mam_catchup_id';
  static const _archiveTime = 'mam_catchup_ts';

  Future<({String? afterId, DateTime? start})> archiveCursor() =>
      transaction(() async {
        final meta = attachedDatabase.metadataDao;
        final afterId = await meta.metaValue(_archiveId);
        final stamp = await meta.metaValue(_archiveTime);
        return (
          afterId: afterId,
          start: stamp == null ? null : DateTime.tryParse(stamp),
        );
      });

  /// Recheck the connection after waiting for the write lock.
  Future<void> saveArchiveCursor(
    String? id,
    DateTime? time, {
    required bool Function() isCurrent,
  }) => transaction(() async {
    if (!isCurrent()) return;
    final meta = attachedDatabase.metadataDao;
    if (id != null && id.isNotEmpty) {
      await meta.setMetaValue(_archiveId, id);
    } else {
      await meta.deleteMetaValue(_archiveId);
    }
    if (time != null) {
      await meta.setMetaValue(_archiveTime, time.toUtc().toIso8601String());
    }
  });

  Future<List<({String kind, String value, DateTime at})>> messageHistory(
    int id,
  ) async {
    final rows = await customSelect(
      'SELECT kind,value,stamp FROM message_history WHERE message_id=? ORDER BY id',
      variables: [Variable.withInt(id)],
    ).get();
    return [
      for (final row in rows)
        (
          kind: row.read<String>('kind'),
          value: row.read<String>('value'),
          at: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('stamp') * 1000,
          ),
        ),
    ];
  }

  /// Update exactly the row resolved in the target conversation.
  Future<int> updateMessageRow(int id, MessagesCompanion changes) => (update(
    attachedDatabase.messages,
  )..where((m) => m.id.equals(id))).write(changes);

  // Sender-chosen ids alone cannot identify the author of an out-of-order edit.
  String _pendingKey(String author, String id) => jsonEncode([author, id]);

  /// Holds a correction until the original message arrives.
  Future<void> upsertPendingCorrection({
    required String chatJid,
    required String targetId,
    required String author,
    required String body,
    required String encMode,
    required DateTime correctedAt,
  }) {
    return into(attachedDatabase.pendingCorrections).insertOnConflictUpdate(
      PendingCorrectionsCompanion.insert(
        chatJid: chatJid,
        targetId: _pendingKey(author, targetId),
        body: body,
        encMode: Value(encMode),
        correctedAt: Value(correctedAt),
      ),
    );
  }

  /// The correction waiting for [targetId], or null.
  ///
  /// Exposed because the failure worth testing for is a held correction being
  /// silently dropped, which leaves a permanently stale message on screen.
  Future<PendingCorrection?> pendingCorrection(
    String chatJid,
    String targetId, {
    String author = 'me',
  }) =>
      (select(attachedDatabase.pendingCorrections)..where(
            (p) =>
                p.chatJid.equals(chatJid) &
                p.targetId.equals(_pendingKey(author, targetId)),
          ))
          .getSingleOrNull();

  /// Drops a held correction, once it has been applied.
  Future<void> clearPendingCorrection(
    String chatJid,
    String targetId,
    String author,
  ) async {
    await (delete(attachedDatabase.pendingCorrections)..where(
          (p) =>
              p.chatJid.equals(chatJid) &
              p.targetId.equals(_pendingKey(author, targetId)),
        ))
        .go();
  }

  /// Records one reactor's full set of emojis on [targetId].
  ///
  /// A reaction broadcast is the *complete* list from that reactor, not a
  /// delta — replacing the set rather than merging is what makes "I took my
  /// reaction back" work. Merging would leave the old row behind forever and
  /// the sender would keep showing a reaction its owner withdrew.
  Future<void> setReactions({
    required String chatJid,
    required String targetId,
    required String reactor,
    required List<String> emojis,
    DateTime? at,
  }) async {
    final stamp = at ?? DateTime.now();
    Expression<bool> matches(Reactions r) =>
        r.chatJid.equals(chatJid) &
        r.targetId.equals(targetId) &
        r.reactor.equals(reactor);
    await transaction(() async {
      final newer =
          await (select(attachedDatabase.reactions)
                ..where(matches)
                ..where((r) => r.reactedAt.isBiggerThanValue(stamp))
                ..limit(1))
              .getSingleOrNull();
      if (newer != null) return;
      await (delete(attachedDatabase.reactions)..where(matches)).go();
      // Keep the withdrawal time so an older archive page cannot restore it.
      final current = emojis.where((emoji) => emoji.isNotEmpty).toSet();
      if (current.isEmpty) current.add('');
      for (final emoji in current) {
        await into(attachedDatabase.reactions).insert(
          ReactionsCompanion.insert(
            chatJid: chatJid,
            targetId: targetId,
            emoji: emoji,
            reactor: reactor,
            reactedAt: Value(stamp),
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
    });
  }

  /// One emoji's reactors, grouped for display.
  ///
  /// Sorted by count so the common reaction leads, which is the order every
  /// other client uses and the one a user reads fastest.
  Future<List<({String emoji, Set<String> reactors, bool mine})>>
  reactionGroups(
    String chatJid,
    String targetId, {
    required String myJid,
  }) async {
    final rows = await allReactions(chatJid, targetId);
    final byEmoji = <String, Set<String>>{};
    final mine = <String>{};
    for (final row in rows) {
      (byEmoji[row.emoji] ??= {}).add(row.reactor);
      if (row.reactor == myJid) mine.add(row.emoji);
    }
    final groups = byEmoji.entries
        .map(
          (e) => (emoji: e.key, reactors: e.value, mine: mine.contains(e.key)),
        )
        .toList();
    groups.sort((a, b) {
      final byCount = b.reactors.length.compareTo(a.reactors.length);
      // Ties break on the emoji itself so the order is stable across rebuilds
      // rather than depending on which reaction arrived first.
      return byCount != 0 ? byCount : a.emoji.compareTo(b.emoji);
    });
    return groups;
  }

  /// Every reaction on [targetId], for storage tests and diagnostics.
  Future<List<Reaction>> allReactions(String chatJid, String targetId) =>
      (select(attachedDatabase.reactions)..where(
            (r) =>
                r.chatJid.equals(chatJid) &
                r.targetId.equals(targetId) &
                r.emoji.equals('').not(),
          ))
          .get();

  /// Records that the server refused the message sent with [stanzaId].
  ///
  /// Returns true when a row was updated, so a caller can tell whether the
  /// failure belonged to a message it still holds.
  Future<bool> markDeliveryFailure(
    String chatJid,
    String stanzaId,
    String reason,
  ) async =>
      await updateSendStatus(
        chatJid,
        stanzaId,
        MessageSendStatus.sendFailed,
        deliveryError: reason,
      ) >
      0;

  /// Meta key: the chat's MAM archive has no messages older than what we hold.
  static String mamOlderExhaustedKey(String chatJid) =>
      'mam_older_exhausted:${chatJid.trim().toLowerCase()}';

  Future<bool> mamOlderExhausted(String chatJid) async =>
      (await attachedDatabase.metadataDao.metaValue(
        mamOlderExhaustedKey(chatJid),
      )) ==
      '1';

  Future<void> setMamOlderExhausted(String chatJid, bool exhausted) {
    final key = mamOlderExhaustedKey(chatJid);
    if (!exhausted) return attachedDatabase.metadataDao.deleteMetaValue(key);
    return attachedDatabase.metadataDao.setMetaValue(key, '1');
  }

  /// Whether we have sent at least one message in the chat with [chatJid]
  /// (Conversations `conversation.sentMessagesCount() > 0`).
  Future<bool> hasSentMessagesTo(String chatJid) async {
    final row =
        await (select(attachedDatabase.messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.incoming.equals(false),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// Messages in conversation order. `timestamp` first (so imported
  /// history sorts correctly), then `id` as the insertion-order
  /// tiebreaker for same-second messages.
  Stream<List<Message>> watchMessages(String chatJid) =>
      watchTimeline(chatJid)
          .map((rows) => [for (final row in rows) row.message]);

  Stream<List<IndexedMessage>> watchTimeline(String chatJid) => _withDownloads(
    select(attachedDatabase.messages)
      ..where((m) => m.chatJid.equals(chatJid))
      ..orderBy([
        (m) => OrderingTerm.asc(m.timestamp),
        (m) => OrderingTerm.asc(m.id),
      ]),
  );

  Expression<bool> get _downloadMatch {
    final d = attachedDatabase.messageDownloads;
    final m = attachedDatabase.messages;
    return d.chat.equalsExp(m.chatJid) & d.event.equalsExp(m.id.cast<String>());
  }

  Stream<List<IndexedMessage>> _withDownloads(
    SimpleSelectStatement<$MessagesTable, Message> query,
  ) {
    final d = attachedDatabase.messageDownloads;
    final m = attachedDatabase.messages;
    return query
        .join([leftOuterJoin(d, _downloadMatch)])
        .map((row) => (message: row.readTable(m), path: row.read(d.path) ?? ''))
        .watch();
  }

  /// Up to [limit] distinct non-empty threads in [chatJid], newest last-message first.
  ///
  /// Monocles `Conversation.recentThreads()` — used on contact / room profile.
  Future<List<RecentMessageThread>> recentMessageThreads(
    String chatJid, {
    int limit = 5,
  }) async {
    final rows =
        await (select(attachedDatabase.messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.threadId.equals('').not(),
              )
              ..orderBy([
                (m) => OrderingTerm.desc(m.timestamp),
                (m) => OrderingTerm.desc(m.id),
              ]))
            .get();
    final seen = <String>{};
    final out = <RecentMessageThread>[];
    for (final m in rows) {
      if (!seen.add(m.threadId)) continue;
      out.add(
        RecentMessageThread(
          threadId: m.threadId,
          threadParent: m.threadParent,
          preview: m.body,
          lastTime: m.timestamp,
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Makes [needle] safe to interpolate into a `LIKE` pattern.
  ///
  /// `%` and `_` are wildcards in SQL, so a user typing them gets matches that
  /// have nothing to do with what they asked for — `%%%` in particular is true
  /// of every row, which turns "I typed three percent signs" into "here is
  /// your entire history". `escape` tells SQLite to treat `\` as the escape
  /// character, so the wildcards become literal.
  ///
  /// Also collapses a needle that is nothing but wildcards to a string that
  /// cannot match, because `ESCAPE` alone leaves `%%%` matching everything.
  static String _likePattern(String needle) {
    final escaped = needle
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    if (escaped.replaceAll(RegExp(r'\\'), '').trim().isEmpty) {
      // Only wildcards (or nothing). There is no honest result for this query.
      return '\\x00';
    }
    return '%$escaped%';
  }

  /// Messages whose body contains [needle], newest first.
  ///
  /// Case-insensitive, because a user typing "ok" is looking for "OK" too, and
  /// because making them reach for a capitals toggle to find their own message
  /// is the kind of friction that gets reported as "search is broken".
  ///
  /// Excludes two kinds of row, because a result the user cannot act on is
  /// worse than a missing result:
  ///   * messages we could not open — their body is a placeholder, and matching
  ///     the placeholder text would send them looking for words nobody wrote;
  ///   * retracted messages — the body is kept on purpose so the sender can
  ///     still read what they said, and a user who deleted it does not expect
  ///     to find it again in search.
  ///
  /// Only ever consulted from a search, never on the message-list path: a `LIKE`
  /// scan per keystroke over a table that grows with the archive is fine, but
  /// running it for every conversation in the chat list is not.
  Stream<List<IndexedMessage>> searchMessages(
    String needle, {
    int limit = 200,
    String? chatJid,
    bool filtered = false,
    DateTime? start,
    DateTime? end,
  }) {
    final text = needle.trim();
    if (text.isEmpty && !filtered) return Stream.value(const []);
    final query = select(attachedDatabase.messages)
      ..where(
        (m) =>
            m.chatJid.isNotInQuery(
              attachedDatabase.conversationsDao.requestJidsQuery(),
            ) &
            m.retracted.equals(false) &
            m.encMode.isNotIn(EncModeToken.failureWires),
      )
      ..orderBy([
        (m) => OrderingTerm.desc(m.timestamp),
        (m) => OrderingTerm.desc(m.id),
      ]);
    if (chatJid != null) query.where((m) => m.chatJid.equals(chatJid));
    if (start != null) {
      query.where((m) => m.timestamp.isBiggerOrEqualValue(start));
    }
    if (end != null) query.where((m) => m.timestamp.isSmallerThanValue(end));
    if (text.isNotEmpty) {
      query.where((m) => m.body.like(_likePattern(text), escapeChar: r'\'));
    }
    if (!filtered) query.limit(limit);
    return _withDownloads(query);
  }

  /// Inserts one message row (no pending-correction merge).
  Future<int> insertMessageRow(
    MessagesCompanion message, {
    String localPath = '',
    MediaFacts? facts,
  }) {
    if (localPath.isEmpty) {
      return into(attachedDatabase.messages).insert(message);
    }
    return transaction(() async {
      final id = await into(attachedDatabase.messages).insert(message);
      await attachedDatabase.downloadsDao.put(
        xmppDownloadKey(message.chatJid.value, id),
        localPath,
        facts: facts,
      );
      return id;
    });
  }

  /// Run inside the caller's transaction. The delete trigger removes index
  /// entries. Only unlink files with no remaining references after commit.
  Future<MessageDeletion> _removeMessages(Expression<bool> filter) async {
    final m = attachedDatabase.messages;
    final d = attachedDatabase.messageDownloads;
    final paths =
        await (selectOnly(m, distinct: true)
              ..join([innerJoin(d, _downloadMatch, useColumns: false)])
              ..addColumns([d.path])
              ..where(filter))
            .map((r) => r.read(d.path)!)
            .get();
    final count = await (delete(
      attachedDatabase.messages,
    )..where((_) => filter)).go();
    return (
      count: count,
      paths: await attachedDatabase.downloadsDao.unreferenced(paths),
    );
  }

  Future<void> _deleteRelated(
    Expression<bool> Function(Expression<String>, Expression<String>) matches,
  ) async {
    await (delete(
      attachedDatabase.pinnedMessages,
    )..where((r) => matches(r.chatJid, r.stanzaId))).go();
    await (delete(
      attachedDatabase.messageTranslations,
    )..where((r) => matches(r.chatJid, r.stanzaId))).go();
    await (delete(
      attachedDatabase.reactions,
    )..where((r) => matches(r.chatJid, r.targetId))).go();
    await (delete(
      attachedDatabase.peerTransCandidates,
    )..where((r) => matches(r.chatJid, r.parentId))).go();
    await (delete(
      attachedDatabase.pendingPeerTrans,
    )..where((r) => matches(r.chatJid, r.parentId))).go();
  }

  Future<MessageDeletion> _deleteHistory(String chatJid) async {
    await attachedDatabase.callsDao.clearCalls(chatJid);
    await attachedDatabase.roomsDao.clearActivity(chatJid);
    await setMamOlderExhausted(chatJid, false);
    await attachedDatabase.outboxDao.clearOutbox(chatJid);
    await (delete(
      attachedDatabase.pendingCorrections,
    )..where((r) => r.chatJid.equals(chatJid))).go();
    await _deleteRelated((jid, _) => jid.equals(chatJid));
    return _removeMessages(attachedDatabase.messages.chatJid.equals(chatJid));
  }

  /// Removes every stored message of one conversation from this device.
  ///
  /// The server is untouched: the other side keeps its copy, and archived
  /// messages will come back on the next MAM fetch. That distinction is why
  /// the UI words this as "clear history on this device".
  Future<MessageDeletion> clearChatMessages(String chatJid) {
    return transaction(() async {
      final result = await _deleteHistory(chatJid);
      await (update(attachedDatabase.chats)
            ..where((c) => c.jid.equals(chatJid)))
          .write(ChatsCompanion(lastActivity: Value(chatActivityEpoch)));
      return result;
    });
  }

  /// Deletes messages with `timestamp < cutoff` (Conversations expiry).
  ///
  /// Use subqueries so large histories never exceed SQLite's parameter limit.
  Future<MessageDeletion> expireMessagesOlderThan(DateTime cutoff) {
    return transaction(() async {
      await (delete(
        attachedDatabase.pendingCorrections,
      )..where((r) => r.correctedAt.isSmallerThanValue(cutoff))).go();
      await attachedDatabase.roomsDao.expireActivity(cutoff);
      final expired = attachedDatabase.messages.timestamp.isSmallerThanValue(
        cutoff,
      );
      final chats =
          await (selectOnly(attachedDatabase.messages, distinct: true)
                ..addColumns([attachedDatabase.messages.chatJid])
                ..where(expired))
              .get();
      for (final row in chats) {
        final chat = row.read(attachedDatabase.messages.chatJid)!;
        final inChat = expired & attachedDatabase.messages.chatJid.equals(chat);
        final ids = selectOnly(attachedDatabase.messages)
          ..addColumns([attachedDatabase.messages.stanzaId])
          ..where(inChat & attachedDatabase.messages.stanzaId.equals('').not());
        final roomIds = selectOnly(attachedDatabase.messages)
          ..addColumns([attachedDatabase.messages.roomStanzaId])
          ..where(
            inChat & attachedDatabase.messages.roomStanzaId.equals('').not(),
          );
        Expression<bool> matches(
          Expression<String> jid,
          Expression<String> id,
        ) => jid.equals(chat) & (id.isInQuery(ids) | id.isInQuery(roomIds));
        await _deleteRelated(matches);
      }
      return _removeMessages(expired);
    });
  }

  // Rows without a protocol ID must never match one another.
  Expression<bool> _outgoingStanza(String chat, String id) => id.isEmpty
      ? const Constant(false)
      : attachedDatabase.messages.chatJid.equals(chat) &
            attachedDatabase.messages.stanzaId.equals(id) &
            attachedDatabase.messages.incoming.equals(false);

  /// Delivery receipts and MUC reflections share the send status transition.
  Future<int> markDelivered(String chatJid, String stanzaId) =>
      updateSendStatus(chatJid, stanzaId, MessageSendStatus.sendReceived);

  /// Updates [sendStatus] for one outgoing stanza id.
  ///
  /// The transition table is deliberately narrow: "handed to stream" is only
  /// reachable from "waiting", and late socket/ack results cannot overwrite a
  /// rejection or receipt. A receipt may still promote an unconfirmed or
  /// failed row because it is positive evidence that the peer saw the message.
  Future<int> updateSendStatus(
    String chatJid,
    String stanzaId,
    int status, {
    String deliveryError = '',
  }) {
    final failed = status == MessageSendStatus.sendFailed;
    return (update(attachedDatabase.messages)..where((m) {
          final outgoing = _outgoingStanza(chatJid, stanzaId);
          // Socket completion, error stanzas and receipts may arrive in any order.
          return switch (status) {
            MessageSendStatus.waiting || MessageSendStatus.unsend =>
              outgoing & m.sendStatus.equals(MessageSendStatus.waiting),
            MessageSendStatus.send || MessageSendStatus.sendFailed =>
              outgoing &
                  m.sendStatus.isIn([
                    MessageSendStatus.waiting,
                    MessageSendStatus.unsend,
                    MessageSendStatus.send,
                  ]),
            MessageSendStatus.sendReceived =>
              outgoing &
                  m.sendStatus.isIn([
                    MessageSendStatus.waiting,
                    MessageSendStatus.unsend,
                    MessageSendStatus.send,
                    MessageSendStatus.sendReceived,
                    MessageSendStatus.sendFailed,
                  ]),
            _ => outgoing,
          };
        }))
        .write(
          MessagesCompanion(
            sendStatus: Value(status),
            deliveryError: Value(failed ? deliveryError : ''),
          ),
        );
  }

  /// Called once before an XMPP account starts sending. Its previous
  /// in-memory transport queue cannot survive a process restart, so locally
  /// queued (`waiting`) and handed-but-unconfirmed (`unsend`) rows both become
  /// visible failures. Row-backed sends resume through explicit retry, which
  /// can revalidate consent, route and payload; only Outbox entries with no
  /// local row auto-replay.
  Future<int> failInterruptedSends() =>
      (update(attachedDatabase.messages)..where(
            (m) =>
                m.incoming.equals(false) &
                m.sendStatus.isIn([
                  MessageSendStatus.waiting,
                  MessageSendStatus.unsend,
                ]),
          ))
          .write(
            const MessagesCompanion(
              sendStatus: Value(MessageSendStatus.sendFailed),
            ),
          );

  /// Corrects the declared track of an outgoing row.
  ///
  /// The row is written as soon as the send is queued — before the track is
  /// resolved, so the bubble is not held up by the peer's PEP round-trips —
  /// and the resolution can substitute a different track. Without this the
  /// badge would keep showing the track the composer was set to rather than
  /// the one the message actually went out on.
  Future<int> updateEncMode(String chatJid, String stanzaId, String encMode) =>
      (update(attachedDatabase.messages)
            ..where((m) => _outgoingStanza(chatJid, stanzaId)))
          .write(MessagesCompanion(encMode: Value(encMode)));

  /// Replaces the body of an outgoing row that has not left yet.
  ///
  /// Used when encrypted auto-translate substitutes the translation for the
  /// text the user typed, so the bubble matches the stanza. The original
  /// stays in [messageTranslations] and is not sent.
  Future<int> updateOutgoingBody(
    String chatJid,
    String stanzaId,
    String body,
  ) =>
      (update(attachedDatabase.messages)
            ..where((m) => _outgoingStanza(chatJid, stanzaId)))
          .write(MessagesCompanion(body: Value(body)));

  /// Fills in the share URL once an HTTP upload that already has a bubble
  /// finishes. The row is inserted first so the file can show upload progress.
  Future<int> updateOutgoingFileUrl(
    String chatJid,
    String stanzaId, {
    required String body,
    required String mediaUrl,
  }) =>
      (update(
        attachedDatabase.messages,
      )..where((m) => _outgoingStanza(chatJid, stanzaId))).write(
        MessagesCompanion(body: Value(body), mediaUrl: Value(mediaUrl)),
      );

  /// Completes the metadata of an outgoing sticker after its upload is ready.
  /// The local row is inserted first so its cached image can render while that
  /// upload is in flight.
  Future<int> updateOutgoingSticker(
    String chatJid,
    String stanzaId, {
    required String body,
    required String mediaUrl,
    required String mediaMime,
    required String mediaName,
  }) =>
      (update(
        attachedDatabase.messages,
      )..where((m) => _outgoingStanza(chatJid, stanzaId))).write(
        MessagesCompanion(
          body: Value(body),
          mediaUrl: Value(mediaUrl),
          mediaMime: Value(mediaMime),
          mediaName: Value(mediaName),
        ),
      );

  Future<MessageDeletion> discardFailed(int id, String chat) =>
      transaction(() async {
        final failed =
            attachedDatabase.messages.id.equals(id) &
            attachedDatabase.messages.chatJid.equals(chat) &
            attachedDatabase.messages.incoming.equals(false) &
            attachedDatabase.messages.sendStatus.equals(
              MessageSendStatus.sendFailed,
            );
        final row = await (select(
          attachedDatabase.messages,
        )..where((m) => failed)).getSingleOrNull();
        if (row != null && row.stanzaId.isNotEmpty) {
          await attachedDatabase.outboxDao.remove(chat, row.stanzaId);
        }
        return _removeMessages(failed);
      });

  /// Only the contiguous run of delivered messages immediately before the
  /// target can be upgraded. A tie is not evidence of a strictly earlier send.
  Future<int> markDisplayed(
    String chatJid,
    String stanzaId,
  ) => transaction(() async {
    final target = await _uniqueMessage(
      chatJid,
      _outgoingStanza(chatJid, stanzaId) &
          attachedDatabase.messages.mucRoute.equals(''),
    );
    if (target == null) return 0;
    final sec = target.timestamp.millisecondsSinceEpoch ~/ 1000;
    final barrier = await customSelect(
      'SELECT timestamp,id FROM messages WHERE chat_jid=? AND (timestamp,id)<(?,?) '
      "AND (timestamp=? OR incoming=1 OR muc_route!='' OR send_status!=?) "
      'ORDER BY timestamp DESC, id DESC LIMIT 1',
      variables: [
        Variable(chatJid),
        Variable(sec),
        Variable(target.id),
        Variable(sec),
        const Variable(MessageSendStatus.sendReceived),
      ],
    ).getSingleOrNull();
    return customUpdate(
      "UPDATE messages SET send_status=?, delivery_error='' WHERE chat_jid=? "
      'AND (timestamp,id)<=(?,?) ${barrier == null ? '' : 'AND (timestamp,id)>(?,?)'}',
      variables: [
        const Variable(MessageSendStatus.sendDisplayed),
        Variable(chatJid),
        Variable(sec),
        Variable(target.id),
        if (barrier != null) ...[
          Variable(barrier.read<int>('timestamp')),
          Variable(barrier.read<int>('id')),
        ],
      ],
      updates: {attachedDatabase.messages},
    );
  });

  Future<Message?> receivedMarkerTarget(String chat, String id) async {
    final row = await _uniqueMessage(
      chat,
      attachedDatabase.messages.stanzaId.equals(id) &
          attachedDatabase.messages.incoming.equals(true) &
          attachedDatabase.messages.mucRoute.equals(''),
    );
    return row?.sender.split('/').first == chat ? row : null;
  }

  /// Unique outgoing row addressed by [id], for delivery/display ownership.
  Future<Message?> outgoingMarkerTarget(String chat, String id) =>
      _uniqueMessage(chat, _outgoingStanza(chat, id));

  /// A sender-chosen id is meaningful only together with the original author.
  /// In particular an unknown server id must never fall back to a PM or origin.
  Future<Message?> groupMarkerTarget(
    String chat,
    String id, {
    String? author,
  }) async {
    if (id.isEmpty) return null;
    final row = author == null
        ? await messageWithRoomId(chat, id)
        : await _uniqueMessage(
            chat,
            attachedDatabase.messages.stanzaId.equals(id) &
                attachedDatabase.messages.sender.equals(author) &
                attachedDatabase.messages.incoming.equals(author != 'me') &
                attachedDatabase.messages.mucRoute.equals(publicRoomRoute),
          );
    if (row == null || !row.publicRoomMessage) return null;
    if (row.incoming
        ? row.sender.split('/').first != chat
        : row.sender != 'me') {
      return null;
    }
    return row;
  }

  /// A group receipt records one member on the addressed message. Only a
  /// complete live audience can advance the permanent delivery status.
  Future<void> noteGroupRead({
    required Message target,
    required String readerJid,
    required Set<String>? audience,
  }) => transaction(() async {
    final reader = readerJid.trim().toLowerCase();
    if (reader.isEmpty) return;
    final row = await messageById(target.id);
    if (row == null ||
        !row.publicRoomMessage ||
        row.chatJid != target.chatJid) {
      return;
    }
    final readers = decodeReadBy(row.readBy);
    final changed = readers.add(reader);
    final displayed =
        !row.incoming &&
        audience != null &&
        audience.isNotEmpty &&
        readers.containsAll(audience) &&
        (row.sendStatus == MessageSendStatus.send ||
            row.sendStatus == MessageSendStatus.sendReceived);
    if (!changed && !displayed) return;
    await (update(
      attachedDatabase.messages,
    )..where((m) => m.id.equals(row.id))).write(
      MessagesCompanion(
        readBy: Value(encodeReadBy(readers)),
        sendStatus: displayed
            ? const Value(MessageSendStatus.sendDisplayed)
            : const Value.absent(),
      ),
    );
  });

  Stream<MessagePreview?> watchLastMessage(String chatJid) {
    final query = select(attachedDatabase.messages)
      ..where((m) => m.chatJid.equals(chatJid))
      ..orderBy([
        (m) => OrderingTerm.desc(m.timestamp),
        (m) => OrderingTerm.desc(m.id),
      ])
      ..limit(1);
    return query
        .watchSingleOrNull()
        .map(
          (row) => row == null
              ? null
              : messagePreview(
                  body: row.body,
                  own: !row.incoming,
                  senderName: occupantNick(row.sender) ?? '',
                  mediaUrl: row.mediaUrl,
                  mediaMime: row.mediaMime,
                  mediaName: row.mediaName,
                  decryptionFailed: EncModeToken.failureWires.contains(
                    row.encMode,
                  ),
                  retracted: row.retracted,
                ),
        )
        .distinct();
  }

  /// The unique stored row addressed by [stanzaId], or null.
  Future<Message?> messageWithStanzaId(String chatJid, String stanzaId) async =>
      (await lookupStanzaId(chatJid, stanzaId)).message;

  /// Delivery must distinguish a missing echo from an ambiguous history.
  Future<({Message? message, bool ambiguous})> lookupStanzaId(
    String chatJid,
    String stanzaId,
  ) async {
    if (stanzaId.isEmpty) return (message: null, ambiguous: false);
    return _lookupMessage(
      chatJid,
      attachedDatabase.messages.stanzaId.equals(stanzaId),
    );
  }

  Future<Message?> messageById(int id) => (select(
    attachedDatabase.messages,
  )..where((m) => m.id.equals(id))).getSingleOrNull();

  /// Parent lookup for peertrans: origin-id / message id, then room stanza-id.
  Future<Message?> messageAddressedInChat(String chatJid, String id) async {
    if (id.isEmpty) return null;
    final byStanza = await messageWithStanzaId(chatJid, id);
    if (byStanza != null) return byStanza;
    return messageWithRoomId(chatJid, id);
  }

  Future<Message?> messageWithRoomId(String chatJid, String id) async {
    if (id.isEmpty) return null;
    return _uniqueMessage(
      chatJid,
      attachedDatabase.messages.roomStanzaId.equals(id),
    );
  }

  // Imported histories may reuse the same origin ID for different senders.
  // An ambiguous reference cannot safely select a message to edit or retract.
  Future<Message?> _uniqueMessage(String chat, Expression<bool> match) async =>
      (await _lookupMessage(chat, match)).message;

  Future<({Message? message, bool ambiguous})> _lookupMessage(
    String chat,
    Expression<bool> match,
  ) async {
    final rows =
        await (select(attachedDatabase.messages)
              ..where((m) => m.chatJid.equals(chat) & match)
              ..limit(2))
            .get();
    return (message: rows.singleOrNull, ambiguous: rows.length > 1);
  }

  /// Fills the room's stanza-id on a message we already stored.
  ///
  /// Conversations `markMessage` / duplicate handling only writes `serverMsgId`
  /// when the row does not have one yet. A later copy must not replace it.
  Future<void> setRoomStanzaId(
    String chatJid,
    String stanzaId,
    String roomStanzaId, {
    String? sender,
  }) async {
    if (stanzaId.isEmpty || roomStanzaId.isEmpty) return;
    await (update(attachedDatabase.messages)..where(
          (m) =>
              m.chatJid.equals(chatJid) &
              m.stanzaId.equals(stanzaId) &
              m.mucRoute.equals(publicRoomRoute) &
              (sender == null
                  ? const Constant(true)
                  : m.sender.equals(sender)) &
              m.roomStanzaId.equals(''),
        ))
        .write(MessagesCompanion(roomStanzaId: Value(roomStanzaId)));
  }

  /// Finds an already-stored inbound message by its stanza id, so that a
  /// second copy (e.g. carbon + direct delivery) is not duplicated.
  Future<int?> findByStanzaId(String chatJid, String stanzaId) async {
    if (stanzaId.isEmpty) return null;
    final row =
        await (select(attachedDatabase.messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.stanzaId.equals(stanzaId),
              )
              ..limit(1))
            .getSingleOrNull();
    return row?.id;
  }

  /// Only one retry may claim a failed message.
  Future<bool> claimRetry(int id) async {
    final count =
        await (update(attachedDatabase.messages)..where(
              (message) =>
                  message.id.equals(id) &
                  message.incoming.equals(false) &
                  message.sendStatus.equals(MessageSendStatus.sendFailed) &
                  message.retracted.equals(false),
            ))
            .write(
              const MessagesCompanion(
                sendStatus: Value(MessageSendStatus.waiting),
                deliveryError: Value(''),
              ),
            );
    return count == 1;
  }
}
