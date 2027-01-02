// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

class ConversationsDao extends DatabaseAccessor<AccountDatabase> {
  ConversationsDao(super.db);

  /// A plaintext warning is acknowledged until the next track selection.
  Future<bool> plaintextAcknowledged(String chatJid) async =>
      await attachedDatabase.metadataDao.metaValue('plaintext_ack:$chatJid') ==
      '1';

  Future<void> acknowledgePlaintext(String chatJid) =>
      attachedDatabase.metadataDao.setMetaValue('plaintext_ack:$chatJid', '1');

  /// The track the user chose for [chatJid], or null to use the global
  /// default.
  Future<Track?> trackOverride(String chatJid) async {
    final row = (await (select(
      attachedDatabase.chats,
    )..where((c) => c.jid.equals(chatJid))).getSingleOrNull())?.trackOverride;
    if (row == null || row.isEmpty) return null;
    return Track.fromStored(row);
  }

  /// Save the override and re-arm the plaintext warning atomically.
  /// A null override restores the global default.
  Future<void> setTrackOverride(String chatJid, Track? track) =>
      transaction(() async {
        final value = Value(track?.stored ?? '');
        await into(attachedDatabase.chats).insert(
          ChatsCompanion(
            jid: Value(chatJid),
            trackOverride: value,
            lastActivity: Value(chatActivityEpoch),
          ),
          onConflict: DoUpdate((_) => ChatsCompanion(trackOverride: value)),
        );
        await attachedDatabase.metadataDao.deleteMetaValue(
          'plaintext_ack:$chatJid',
        );
      });

  /// Bare JIDs of MODE_MULTI chats. Contacts must not list these.
  Future<Set<String>> groupChatJids() async {
    final rows = await (select(
      attachedDatabase.chats,
    )..where((c) => c.isGroup.equals(true))).get();
    return {for (final c in rows) c.jid};
  }

  /// Subquery shared by the conversation list and message search.
  JoinedSelectStatement<$MetaTable, MetaData> requestJidsQuery() =>
      selectOnly(attachedDatabase.meta)
        ..addColumns([attachedDatabase.meta.value])
        ..where(attachedDatabase.meta.key.like('request:%'));

  Future<bool> trustedContact(String jid) async =>
      await attachedDatabase.contactsDao.rosterEntry(jid) != null ||
      await attachedDatabase.metadataDao.metaValue('trusted:$jid') == '1';
  Future<bool> knownPeer(String jid) async =>
      await trustedContact(jid) ||
      await attachedDatabase.messagesDao.hasSentMessagesTo(jid);

  Future<void> clearMessageRequest(String jid) async {
    final meta = attachedDatabase.metadataDao;
    if (await meta.metaValue('request:$jid') != null) {
      await meta.deleteMetaValue('request:$jid');
    }
  }

  Future<void> reviewPeer(String jid) => into(attachedDatabase.meta).insert(
    MetaCompanion(key: Value('request:$jid'), value: Value(jid)),
    mode: InsertMode.insertOrIgnore,
  );

  Future<List<String>> resolveMessageRequest(
    String jid, {
    required bool accept,
  }) => transaction(() async {
    if (await attachedDatabase.metadataDao.metaValue('request:$jid') != jid) {
      return <String>[];
    }
    await attachedDatabase.metadataDao.deleteMetaValue('request:$jid');
    if (accept) {
      await attachedDatabase.metadataDao.setMetaValue('trusted:$jid', '1');
    } else if (!await knownPeer(jid)) {
      return (await deleteChat(jid)).paths;
    }
    return <String>[];
  });

  Stream<List<Chat>> watchChats({
    bool requestsOnly = false,
    bool includeArchived = false,
    bool archivedOnly = false,
  }) {
    final query = select(attachedDatabase.chats)
      ..orderBy([
        (c) => OrderingTerm.desc(c.pinned),
        (c) => OrderingTerm.desc(c.lastActivity),
        (c) => OrderingTerm.asc(c.jid),
      ]);
    final pending = requestJidsQuery();
    query.where(
      (c) =>
          requestsOnly ? c.jid.isInQuery(pending) : c.jid.isNotInQuery(pending),
    );
    // Applied conditionally rather than as a Dart bool folded into the SQL
    // expression: `includeArchived || !archived` makes the query depend on a
    // value that is not in the database, so the same stream cannot serve both
    // lists and the two can drift apart.
    if (archivedOnly) {
      query.where((c) => c.archived.equals(true));
    } else if (!includeArchived) {
      query.where((c) => c.archived.equals(false));
    }
    return query.watch();
  }

  /// Archived conversations only.
  ///
  /// A separate method rather than a flag on [watchChats], because "the
  /// archive" is a place the user goes and "everything" is not; a caller that
  /// has to remember which combination of flags means what is how the archive
  /// ends up showing the whole chat list.
  Stream<List<Chat>> watchArchivedChats() =>
      watchChats(includeArchived: true, archivedOnly: true);

  /// Stores [nickname] as [chatJid]'s display name, or clears it when null.
  ///
  /// A row that does not exist yet is created, the same way pinning a chat
  /// before its first message is. The value is [LocalNickname.encode]; an
  /// empty column means unset, so a later roster or bookmark sync can still
  /// supply [Chats.title].
  Future<void> setLocalNickname(String chatJid, LocalNickname? nickname) async {
    final value = nickname?.encode() ?? '';
    final changed =
        await (update(attachedDatabase.chats)
              ..where((c) => c.jid.equals(chatJid)))
            .write(ChatsCompanion(localNickname: Value(value)));
    if (changed != 0) return;
    await upsertChat(chatJid);
    await (update(attachedDatabase.chats)..where((c) => c.jid.equals(chatJid)))
        .write(ChatsCompanion(localNickname: Value(value)));
  }

  /// Stores [raw] as [chatJid]'s appearance, or clears it when null.
  ///
  /// Cleared rather than stored as the default encoding: a row of defaults is a
  /// list of conversations that once had a setting, which is not a thing, and it
  /// would stop a later change of the app's own defaults from reaching them.
  Future<void> setChatAppearance(String chatJid, String? raw) async {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) {
      await (update(attachedDatabase.chats)
            ..where((c) => c.jid.equals(chatJid)))
          .write(const ChatsCompanion(appearance: Value('')));
      return;
    }
    final changed =
        await (update(attachedDatabase.chats)
              ..where((c) => c.jid.equals(chatJid)))
            .write(ChatsCompanion(appearance: Value(value)));
    if (changed == 0) {
      // Appearance set before the conversation has a row — the same case as
      // pinning a chat that has never had a message.
      await upsertChat(chatJid);
      await (update(attachedDatabase.chats)
            ..where((c) => c.jid.equals(chatJid)))
          .write(ChatsCompanion(appearance: Value(value)));
    }
  }

  /// Last group topic dismissed by this account.
  ///
  /// Compared to the live subject: equal → hide the floating banner; different
  /// (or missing) → show again until they open the detail and dismiss.
  Future<String?> readTopic(String chatJid) =>
      attachedDatabase.metadataDao.metaValue('read_topic:$chatJid');

  Future<void> setReadTopic(String chatJid, String subject) async {
    final trimmed = subject.trim();
    if (trimmed.isEmpty) {
      await attachedDatabase.metadataDao.deleteMetaValue('read_topic:$chatJid');
      return;
    }
    await attachedDatabase.metadataDao.setMetaValue(
      'read_topic:$chatJid',
      trimmed,
    );
  }

  /// Commit the exact rendered boundary, badge and optional marker candidate
  /// together. A later arrival, even in the same second, is not part of this
  /// read. Manual inbox actions and other devices do not request a marker.
  Future<Message?> markChatRead(
    String chatJid, {
    DateTime? at,
    int? throughId,
    bool selectMarker = false,
  }) => transaction(() async {
    final chat = await getChat(chatJid);
    if (chat == null) return null;
    final previous = chat.lastReadAt.millisecondsSinceEpoch ~/ 1000;
    var seconds = (at ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    if (throughId != null) {
      final row = await attachedDatabase.messagesDao.messageById(throughId);
      if (row == null ||
          row.chatJid != chatJid ||
          row.timestamp.millisecondsSinceEpoch ~/ 1000 != seconds) {
        return null;
      }
    } else if (at == null) {
      // An explicit mark-all also covers a clock change or a future-dated import.
      seconds = seconds < previous ? previous : seconds;
      final latest = chat.lastActivity.millisecondsSinceEpoch ~/ 1000;
      if (seconds < latest) seconds = latest;
    }
    if (seconds < previous) return null;
    final id =
        throughId ??
        (await customSelect(
          'SELECT MAX(id) AS id FROM messages WHERE chat_jid=? AND timestamp=?',
          variables: [Variable(chatJid), Variable(seconds)],
        ).getSingle()).readNullable<int>('id') ??
        0;
    // Older databases only persisted seconds. Preserve the already-read
    // prefix of the tied arrivals, rather than resending its marker.
    final oldId =
        chat.lastReadId ??
        (await customSelect(
          'SELECT id FROM (SELECT id,timestamp FROM messages WHERE chat_jid=? '
          'AND incoming=1 AND silent_history=0 AND timestamp>=? '
          'ORDER BY timestamp DESC, id DESC LIMIT 1 OFFSET ?) WHERE timestamp=?',
          variables: [
            Variable(chatJid),
            Variable(previous),
            Variable(chat.unreadCount),
            Variable(previous),
          ],
        ).getSingleOrNull())?.read<int>('id') ??
        0;
    if (seconds == previous && id < oldId && throughId != null) return null;
    final end = seconds == previous && id < oldId ? oldId : id;
    final advanced = seconds > previous || end > oldId;
    if (!advanced && chat.unreadCount == 0) return null;
    Message? candidate;
    if (advanced && selectMarker && chat.unreadCount > 0) {
      // Choose the last newly read non-PM first. If it is unmarkable or
      // unaddressable the caller must not fall back to an older message.
      final route = chat.isGroup
          ? "(muc_route = ? OR (muc_route='' AND room_stanza_id!=''))"
          : "muc_route = ''";
      candidate = await customSelect(
        'SELECT * FROM messages WHERE chat_jid=? AND incoming=1 AND silent_history=0 '
        'AND (timestamp,id)>(?,?) AND (timestamp,id)<=(?,?) AND $route '
        'ORDER BY timestamp DESC, id DESC LIMIT 1',
        variables: [
          Variable(chatJid),
          Variable(previous),
          Variable(oldId),
          Variable(seconds),
          Variable(end),
          if (chat.isGroup) Variable(publicRoomRoute),
        ],
      ).map((row) => attachedDatabase.messages.map(row.data)).getSingleOrNull();
    }
    await customUpdate(
      'UPDATE chats SET last_read_at=?, last_read_id=?, '
      '(unread_count, unread_mentions) = ('
      ' SELECT MIN(unread_count, COUNT(*)), MIN(unread_mentions, COALESCE(SUM(mentions_me),0)) '
      ' FROM messages WHERE chat_jid=? AND incoming=1 AND silent_history=0 '
      ' AND (timestamp,id)>(?,?)) WHERE jid=?',
      variables: [
        Variable(seconds),
        Variable(end),
        Variable(chatJid),
        Variable(seconds),
        Variable(end),
        Variable(chatJid),
      ],
      updates: {attachedDatabase.chats},
    );
    return candidate;
  });

  /// Marks a conversation unread from the chat list (user action, not an
  /// arrival). Keeps an existing larger count; a read chat gets a 1 badge.
  Future<void> markChatManuallyUnread(String chatJid) async {
    await customUpdate(
      'UPDATE chats SET unread_count = CASE WHEN unread_count > 0 '
      'THEN unread_count ELSE 1 END WHERE jid = ?',
      variables: [Variable(chatJid)],
      updates: {attachedDatabase.chats},
    );
  }

  /// Count live arrivals atomically, including those in the read marker's
  /// second. Ignore older archive replays.
  Future<void> markChatUnread(
    String chatJid, {
    required DateTime arrivedAt,
    bool mentionsMe = false,
  }) async {
    // Raw SQL because drift's typed update cannot express
    // `unread_count = unread_count + 1`. The guard is in the same statement on
    // purpose: archive replay delivers old messages, and counting those would
    // show a badge for a conversation the user has already read.
    //
    // Seconds, not milliseconds: that is what drift stores a DateTime as, and
    // getting it wrong makes the comparison always false, so every replayed
    // message counts and the guard is quietly dead.
    final mentionBump = mentionsMe
        ? ', unread_mentions = unread_mentions + 1'
        : '';
    await customUpdate(
      'UPDATE chats SET unread_count = unread_count + 1$mentionBump '
      'WHERE jid = ? AND last_read_at <= ?',
      variables: [
        Variable(chatJid),
        Variable(arrivedAt.millisecondsSinceEpoch ~/ 1000),
      ],
      updates: {attachedDatabase.chats},
    );
  }

  /// Sets one of the per-conversation switches.
  Future<void> setChatFlag(
    String chatJid, {
    bool? pinned,
    bool? muted,
    bool? alwaysNotify,
    bool? archived,
  }) async {
    final updated =
        await (update(
          attachedDatabase.chats,
        )..where((c) => c.jid.equals(chatJid))).write(
          ChatsCompanion(
            pinned: pinned == null ? const Value.absent() : Value(pinned),
            muted: muted == null ? const Value.absent() : Value(muted),
            alwaysNotify: alwaysNotify == null
                ? const Value.absent()
                : Value(alwaysNotify),
            archived: archived == null ? const Value.absent() : Value(archived),
          ),
        );
    if (updated == 0) {
      // Pinning a conversation that has no row yet — opening a chat from a JID
      // and pinning it before any message exists. Creating the row keeps
      // "the flag is set" independent of "the conversation exists".
      await upsertChat(chatJid);
      await (update(
        attachedDatabase.chats,
      )..where((c) => c.jid.equals(chatJid))).write(
        ChatsCompanion(
          pinned: pinned == null ? const Value.absent() : Value(pinned),
          muted: muted == null ? const Value.absent() : Value(muted),
          alwaysNotify: alwaysNotify == null
              ? const Value.absent()
              : Value(alwaysNotify),
          archived: archived == null ? const Value.absent() : Value(archived),
        ),
      );
    }
  }

  /// Conversations-style notification mode for [chatJid].
  Future<void> setChatNotifyMode(String chatJid, ChatNotifyMode mode) {
    final flags = mode.storageFlags;
    return setChatFlag(
      chatJid,
      muted: flags.muted,
      alwaysNotify: flags.alwaysNotify,
    );
  }

  /// Notification mode plus the Still notify list. The list is kept even
  /// when the mode is [ChatNotifyMode.all], so switching back does not
  /// drop the checks.
  Future<void> setChatNotifySettings(
    String chatJid, {
    required ChatNotifyMode mode,
    required List<String> except,
  }) async {
    await setChatNotifyMode(chatJid, mode);
    await (update(attachedDatabase.chats)..where((c) => c.jid.equals(chatJid)))
        .write(ChatsCompanion(notifyExcept: Value(encodeNotifyExcept(except))));
  }

  /// Creates or updates a chat row.
  ///
  /// New rows get [at], or [chatActivityEpoch] when omitted (no messages yet).
  /// On conflict, [lastActivity] is left alone unless [at] is passed — roster
  /// sync must not rewrite every contact's time to "now".
  ///
  /// [isGroup] / [mucNick] / [mucPrivateNonAnonymous] are optional so a later
  /// 1:1 upsert cannot wipe a room's MODE_MULTI flags.
  Future<void> upsertChat(
    String jid, {
    String? title,
    DateTime? at,
    bool? isGroup,
    String? mucNick,
    bool? mucPrivateNonAnonymous,
  }) async {
    final row = ChatsCompanion(
      jid: Value(jid),
      // New rows need a title; omit [title] and we seed with the address.
      title: Value(title ?? jid),
      lastActivity: Value(at ?? chatActivityEpoch),
      isGroup: isGroup != null ? Value(isGroup) : const Value.absent(),
      mucNick: mucNick != null ? Value(mucNick) : const Value.absent(),
      mucPrivateNonAnonymous: mucPrivateNonAnonymous != null
          ? Value(mucPrivateNonAnonymous)
          : const Value.absent(),
    );
    // Drift cannot emit `DO UPDATE SET` with zero columns. When the caller
    // only ensures the row exists, insert-or-ignore leaves an existing title /
    // nick / flags alone.
    final hasConflictUpdate =
        title != null ||
        at != null ||
        isGroup != null ||
        mucNick != null ||
        mucPrivateNonAnonymous != null;
    if (!hasConflictUpdate) {
      await into(attachedDatabase.chats)
          .insert(row, mode: InsertMode.insertOrIgnore);
      return;
    }
    await into(attachedDatabase.chats).insert(
      row,
      onConflict: DoUpdate(
        (_) => ChatsCompanion(
          // Never clobber a bookmark/disco name just because a message arrived
          // without an explicit title.
          title: title != null ? Value(title) : const Value.absent(),
          lastActivity: at != null ? Value(at) : const Value.absent(),
          isGroup: isGroup != null ? Value(isGroup) : const Value.absent(),
          mucNick: mucNick != null ? Value(mucNick) : const Value.absent(),
          mucPrivateNonAnonymous: mucPrivateNonAnonymous != null
              ? Value(mucPrivateNonAnonymous)
              : const Value.absent(),
        ),
      ),
    );
  }

  /// One conversation row, or null.
  Future<Chat?> getChat(String jid) => (select(
    attachedDatabase.chats,
  )..where((c) => c.jid.equals(jid))).getSingleOrNull();

  /// Claim the leave once, even when a local action races its server echo.
  Future<bool> clearRoomNick(String jid, {String? expectedNick}) async =>
      await (update(attachedDatabase.chats)..where(
            (c) =>
                c.jid.equals(jid) &
                c.isGroup.equals(true) &
                (expectedNick == null
                    ? c.mucNick.equals('').not()
                    : c.mucNick.equals(expectedNick)),
          ))
          .write(const ChatsCompanion(mucNick: Value(''))) >
      0;

  /// A delayed disco response cannot recreate a deleted chat or update a
  /// room we have already left.
  Future<void> updateRoomEncryption(String jid, String nick, bool enabled) =>
      (update(attachedDatabase.chats)..where(
            (c) =>
                c.jid.equals(jid) &
                c.isGroup.equals(true) &
                c.mucNick.equals(nick) &
                c.mucPrivateNonAnonymous.equals(enabled).not(),
          ))
          .write(ChatsCompanion(mucPrivateNonAnonymous: Value(enabled)));

  /// Only replace a placeholder, even if a bookmark was renamed during disco.
  Future<bool> fillRoomTitle(String jid, String nick, String name) async =>
      await (update(attachedDatabase.chats)..where(
            (c) =>
                c.jid.equals(jid) &
                c.isGroup.equals(true) &
                c.mucNick.equals(nick) &
                c.title.isIn(['', jid, jid.split('@').first]) &
                c.title.equals(name).not(),
          ))
          .write(ChatsCompanion(title: Value(name))) >
      0;

  /// A bookmark can supply the nick before discovery supplies the policy.
  Stream<({String nick, bool encryptable})> watchRoomAccess(String jid) =>
      (selectOnly(attachedDatabase.chats)
            ..addColumns([
              attachedDatabase.chats.mucNick,
              attachedDatabase.chats.mucPrivateNonAnonymous,
            ])
            ..where(attachedDatabase.chats.jid.equals(jid)))
          .watchSingleOrNull()
          .map(
            (row) => (
              nick: row?.read(attachedDatabase.chats.mucNick) ?? '',
              encryptable:
                  row?.read(attachedDatabase.chats.mucPrivateNonAnonymous) ??
                  false,
            ),
          )
          .distinct();

  /// Rooms with a nick to rejoin after login (Conversations connectMultiMode).
  Future<List<Chat>> groupChatsForJoin() => (select(
    attachedDatabase.chats,
  )..where((c) => c.isGroup.equals(true) & c.mucNick.equals('').not())).get();

  /// Bumps [chatJid] lastActivity when [ts] is newer.
  Future<void> bumpChatActivityIfNewer(String chatJid, DateTime ts) {
    return (update(attachedDatabase.chats)..where(
          (c) => c.jid.equals(chatJid) & c.lastActivity.isSmallerThanValue(ts),
        ))
        .write(ChatsCompanion(lastActivity: Value(ts)));
  }

  /// Drops a chat row and its messages/pins (after room destroy / leave wipe).
  Future<MessageDeletion> deleteChat(String chatJid) {
    return transaction(() async {
      await attachedDatabase.metadataDao.deleteMetaValue('request:$chatJid');
      await attachedDatabase.metadataDao.deleteMetaValue('trusted:$chatJid');
      await attachedDatabase.metadataDao.deleteMetaValue('read_topic:$chatJid');
      await attachedDatabase.translationsDao.clearChatTranslationChoice(
        chatJid,
      );
      final result = await attachedDatabase.messagesDao.clearChatMessages(
        chatJid,
      );
      await (delete(
        attachedDatabase.chatTranslateSettings,
      )..where((s) => s.chatJid.equals(chatJid))).go();
      await (delete(
        attachedDatabase.chats,
      )..where((c) => c.jid.equals(chatJid))).go();
      await attachedDatabase.draftsDao.setXmppDraft(chatJid, null);
      await attachedDatabase.metadataDao.deleteMetaValue(
        'plaintext_ack:$chatJid',
      );
      await attachedDatabase.roomsDao.clearRoomState(chatJid);
      await attachedDatabase.cacheDao.forgetAvatar(chatJid);
      return result;
    });
  }
}
