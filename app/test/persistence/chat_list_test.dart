// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Chat-list bookkeeping: pinned order, mute, archive, unread counts.
//
// The unread count is the part worth being careful about. It is the one number
// the user checks against reality — "the badge said 3 and there were 2" — so
// every test here is about it not drifting.

import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';

void main() {
  late AccountDatabase db;

  setUp(() => db = AccountDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  DateTime clock(int seconds) => DateTime(2026).add(Duration(seconds: seconds));

  Future<void> touch(String jid, int at) =>
      db.conversationsDao.upsertChat(jid, at: clock(at));

  test('read marker excludes a later arrival in the same second', () async {
    const chat = 'alice@example.org';
    await XmppMessageStore(db).syncChat(chat);
    for (final id in ['seen', 'later']) {
      await db.messagesDao.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value(chat),
          sender: const Value(chat),
          body: Value(id),
          incoming: const Value(true),
          timestamp: Value(clock(2)),
          stanzaId: Value(id),
          markable: const Value(true),
          mentionsMe: const Value(true),
        ),
      );
      await db.conversationsDao.markChatUnread(
        chat,
        arrivedAt: clock(2),
        mentionsMe: true,
      );
    }
    final first = (await db.select(db.messages).get()).first;
    final candidate = await db.conversationsDao.markChatRead(
      chat,
      at: first.timestamp,
      throughId: first.id,
      selectMarker: true,
    );
    final row = await db.conversationsDao.getChat(chat);
    expect(row!.unreadCount, 1);
    expect(row.unreadMentions, 1);
    expect(row.lastReadId, first.id);
    expect(candidate?.stanzaId, 'seen');
    final second = (await db.select(db.messages).get()).last;
    Future<Message?> read(Message m) => db.conversationsDao.markChatRead(
      chat,
      at: m.timestamp,
      throughId: m.id,
      selectMarker: true,
    );
    expect(
      (await Future.wait([read(second), read(second)]))
          .nonNulls
          .single
          .stanzaId,
      'later',
    );
    expect(await read(first), isNull);
    await db.conversationsDao.markChatRead(chat, at: clock(1));
    expect((await db.conversationsDao.getChat(chat))!.lastReadId, second.id);
    expect((await db.conversationsDao.getChat(chat))!.unreadCount, 0);
    expect((await db.conversationsDao.getChat(chat))!.unreadMentions, 0);
  });

  test(
    'a legacy second-only read watermark does not resend already-read markers',
    () async {
      const chat = 'legacy@example.org';
      await XmppMessageStore(db).syncChat(chat);
      for (final id in ['seen', 'later']) {
        await db.messagesDao.insertMessageRow(
          MessagesCompanion(
            chatJid: const Value(chat),
            sender: const Value(chat),
            body: Value(id),
            incoming: const Value(true),
            timestamp: Value(clock(2)),
            stanzaId: Value(id),
            markable: const Value(true),
          ),
        );
        await db.conversationsDao.markChatUnread(chat, arrivedAt: clock(2));
      }
      final rows = await db.select(db.messages).get();
      final seenRow = rows.firstWhere((m) => m.stanzaId == 'seen');
      final laterRow = rows.firstWhere((m) => m.stanzaId == 'later');
      expect(
        (await db.conversationsDao.markChatRead(
          chat,
          at: seenRow.timestamp,
          throughId: seenRow.id,
          selectMarker: true,
        ))?.stanzaId,
        'seen',
      );
      expect((await db.conversationsDao.getChat(chat))!.unreadCount, 1);
      // A database migrated from the second-precision schema has no
      // `last_read_id`, so the already-read prefix must come from the count.
      await db.customStatement(
        'UPDATE chats SET last_read_id=NULL WHERE jid=?',
        [chat],
      );
      expect(
        await db.conversationsDao.markChatRead(
          chat,
          at: seenRow.timestamp,
          throughId: seenRow.id,
          selectMarker: true,
        ),
        isNull,
      );
      final chatRow = (await db.conversationsDao.getChat(chat))!;
      expect(chatRow.unreadCount, 1);
      expect(chatRow.lastReadId, seenRow.id);
      expect(
        (await db.conversationsDao.markChatRead(
          chat,
          at: laterRow.timestamp,
          throughId: laterRow.id,
          selectMarker: true,
        ))?.stanzaId,
        'later',
      );
      expect((await db.conversationsDao.getChat(chat))!.unreadCount, 0);
    },
  );

  test('chats stream is ordered by most recent activity', () async {
    await db.conversationsDao.upsertChat('a@example.org', at: clock(10));
    await db.conversationsDao.upsertChat('b@example.org', at: clock(20));
    var rows = await db.conversationsDao.watchChats().first;
    expect(rows.first.jid, 'b@example.org');

    // Activity in the older chat moves it to the top.
    await XmppMessageStore(db).insertMessage(
      MessagesCompanion(
        chatJid: const Value('a@example.org'),
        sender: const Value('me'),
        body: const Value('x'),
        timestamp: Value(clock(30)),
        incoming: const Value(false),
      ),
    );
    rows = await db.conversationsDao.watchChats().first;
    expect(rows.first.jid, 'a@example.org');
  });

  test('upsertChat is idempotent and keeps a single row per JID', () async {
    await db.conversationsDao.upsertChat(
      'bob@example.org',
      title: 'Bob',
      at: clock(0),
    );
    await db.conversationsDao.upsertChat(
      'bob@example.org',
      title: 'Bob B',
      at: clock(0),
    );
    final chats = await db.conversationsDao.watchChats().first;
    expect(chats.length, 1);
    expect(chats.single.title, 'Bob B');
    expect(await db.contactsDao.allRosterEntries(), isEmpty);
  });

  test('new chats without messages start at the activity epoch', () async {
    await db.conversationsDao.upsertChat('bob@example.org', title: 'Bob');
    final chat = (await db.conversationsDao.watchChats().first).single;
    expect(chat.lastActivity, chatActivityEpoch);
  });

  test('roster-style upsert does not overwrite lastActivity', () async {
    await db.conversationsDao.upsertChat('bob@example.org', at: clock(50));
    await db.conversationsDao.upsertChat('bob@example.org', title: 'Bob');
    final chat = (await db.conversationsDao.watchChats().first).single;
    expect(chat.title, 'Bob');
    expect(chat.lastActivity, clock(50));
  });

  test(
    'a display name survives a roster title update and can be cleared',
    () async {
      // The title column is rewritten from the roster and from bookmarks.
      // The display name is the name the user set, so that rewrite must not
      // take it with it.
      await db.conversationsDao.upsertChat('bob@example.org', title: 'Bob');
      await db.conversationsDao.setLocalNickname(
        'bob@example.org',
        LocalNickname.tryParse('Bobby'),
      );
      await db.conversationsDao.upsertChat('bob@example.org', title: 'Robert');
      final kept = await db.conversationsDao.getChat('bob@example.org');
      expect(kept!.title, 'Robert');
      expect(kept.conversationName, 'Bobby');
      expect(LocalNickname.decode(kept.localNickname)?.value, 'Bobby');

      await db.conversationsDao.setLocalNickname(
        'carol@example.org',
        LocalNickname.tryParse('C'),
      );
      final created = await db.conversationsDao.getChat('carol@example.org');
      expect(created, isNotNull);
      expect(created!.conversationName, 'C');

      await db.conversationsDao.setLocalNickname('bob@example.org', null);
      final cleared = await db.conversationsDao.getChat('bob@example.org');
      expect(cleared!.localNickname, isEmpty);
      expect(cleared.conversationName, 'Robert');
    },
  );

  test('clearChatMessages resets lastActivity to the epoch', () async {
    await db.conversationsDao.upsertChat('bob@example.org', at: clock(10));
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('me'),
        body: const Value('hi'),
        timestamp: Value(clock(20)),
        incoming: const Value(false),
      ),
    );
    await db.messagesDao.clearChatMessages('bob@example.org');
    expect(
      (await db.conversationsDao.watchChats().first).single.lastActivity,
      chatActivityEpoch,
    );
  });

  test('Still notify list survives a mode change', () async {
    await db.conversationsDao.upsertChat(
      'room@conference.example',
      isGroup: true,
    );
    await db.conversationsDao.setChatNotifySettings(
      'room@conference.example',
      mode: ChatNotifyMode.never,
      except: const ['alice@example.org', 'nick:bob'],
    );
    final muted = await db.conversationsDao.getChat('room@conference.example');
    expect(muted!.muted, isTrue);
    expect(decodeNotifyExcept(muted.notifyExcept), [
      'alice@example.org',
      'nick:bob',
    ]);

    await db.conversationsDao.setChatNotifyMode(
      'room@conference.example',
      ChatNotifyMode.all,
    );
    final unmuted = await db.conversationsDao.getChat(
      'room@conference.example',
    );
    expect(unmuted!.muted, isFalse);
    expect(decodeNotifyExcept(unmuted.notifyExcept), [
      'alice@example.org',
      'nick:bob',
    ]);
  });

  test(
    'pinning overrides activity and JID tie breaks until unpinned',
    () async {
      await touch('z@example.org', 10);
      await touch('a@example.org', 10);
      await touch('new@example.org', 20);
      Future<List<String>> order() async =>
          (await db.conversationsDao.watchChats().first)
              .map((c) => c.jid)
              .toList();

      await db.conversationsDao.setChatFlag('z@example.org', pinned: true);
      expect(await order(), [
        'z@example.org',
        'new@example.org',
        'a@example.org',
      ]);
      await db.conversationsDao.setChatFlag('z@example.org', pinned: false);
      expect(await order(), [
        'new@example.org',
        'a@example.org',
        'z@example.org',
      ]);
    },
  );

  test('archive partitions the inbox even for pinned chats', () async {
    const kept = 'kept@example.org';
    const hidden = 'hidden@example.org';
    await touch(kept, 20);
    await touch(hidden, 10);
    await db.conversationsDao.setChatFlag(hidden, pinned: true);
    await db.conversationsDao.setChatFlag(hidden, archived: true);
    expect((await db.conversationsDao.watchChats().first).single.jid, kept);
    expect(
      (await db.conversationsDao.watchArchivedChats().first).single.jid,
      hidden,
    );
    expect(
      (await db.conversationsDao.watchChats(includeArchived: true).first).map(
        (c) => c.jid,
      ),
      [hidden, kept],
    );

    await db.conversationsDao.setChatFlag(kept, archived: true);
    expect(await db.conversationsDao.watchChats().first, isEmpty);
    expect(await db.conversationsDao.watchArchivedChats().first, hasLength(2));
  });

  group('mute', () {
    test('is stored per conversation', () async {
      await touch('a@example.org', 10);
      await touch('b@example.org', 10);
      await db.conversationsDao.setChatFlag('a@example.org', muted: true);
      final rows = {
        for (final c in await db.conversationsDao.watchChats().first)
          c.jid: c.muted,
      };
      expect(rows['a@example.org'], isTrue);
      expect(rows['b@example.org'], isFalse);
    });

    test('setting one flag leaves the others alone', () async {
      // A partial update must not reset the flags it does not mention: pinning a
      // muted conversation silently unmuting it would be a bug the user can
      // only notice by being surprised by a notification.
      await touch('a@example.org', 10);
      await db.conversationsDao.setChatFlag('a@example.org', muted: true);
      await db.conversationsDao.setChatFlag('a@example.org', pinned: true);
      final row = (await db.conversationsDao.watchChats().first).single;
      expect(row.muted, isTrue);
      expect(row.pinned, isTrue);
    });

    test('a flag can be set before the conversation exists', () async {
      await db.conversationsDao.setChatFlag('new@example.org', pinned: true);
      final row = (await db.conversationsDao.watchChats().first).single;
      expect(row.jid, 'new@example.org');
      expect(row.pinned, isTrue);
    });
  });

  group('unread count', () {
    test('the inbox observes live arrivals and read markers but ignores older replay', () async {
      const jid = 'a@example.org';
      await XmppMessageStore(db).syncChat(jid);
      await db.conversationsDao.markChatRead(jid, at: clock(10));
      await db.conversationsDao.markChatUnread(jid, arrivedAt: clock(9));
      final inbox = StreamIterator(db.conversationsDao.watchChats());
      addTearDown(inbox.cancel);
      Future<Chat> next() async {
        expect(
          await inbox.moveNext().timeout(const Duration(seconds: 3)),
          isTrue,
        );
        return inbox.current.single;
      }

      expect((await next()).unreadCount, 0);
      // A new arrival may share the read marker's second in Drift.
      await db.conversationsDao.markChatUnread(
        jid,
        arrivedAt: clock(10).add(const Duration(milliseconds: 1)),
      );
      expect((await next()).unreadCount, 1);
      await db.conversationsDao.markChatRead(jid, at: clock(11));
      final read = await next();
      expect(read.unreadCount, 0);
      expect(read.lastReadAt, clock(11));
    });

    test('concurrent arrivals increment independently', () async {
      const jid = 'a@example.org';
      await XmppMessageStore(db).syncChat(jid);
      await db.conversationsDao.markChatRead(jid, at: clock(10));
      await Future.wait([
        db.conversationsDao.markChatUnread(jid, arrivedAt: clock(11)),
        db.conversationsDao.markChatUnread(jid, arrivedAt: clock(12)),
      ]);
      expect(
        (await db.conversationsDao.watchChats().first).single.unreadCount,
        2,
      );
    });

    test(
      'mark-read keeps messages that arrived after the leave marker',
      () async {
        // dispose → unawaited markRead: a message can land (and bump the
        // counter) before the SQL runs. Forcing unread to 0 would hide it.
        await XmppMessageStore(db).syncChat('a@example.org');
        await db.conversationsDao.markChatRead('a@example.org', at: clock(1));
        await db.messagesDao.insertMessageRow(
          MessagesCompanion(
            chatJid: const Value('a@example.org'),
            sender: const Value('room@example.org/bob'),
            body: const Value('hey Alice'),
            incoming: const Value(true),
            timestamp: Value(clock(2)),
            mentionsMe: const Value(true),
          ),
        );
        await db.conversationsDao.markChatUnread(
          'a@example.org',
          arrivedAt: clock(2),
          mentionsMe: true,
        );
        // Late mark-read with the *leave* time, not "now".
        await db.conversationsDao.markChatRead('a@example.org', at: clock(1));
        final row = (await db.conversationsDao.watchChats().first).single;
        expect(row.unreadCount, 1);
        expect(row.unreadMentions, 1);
      },
    );

    test('marking an unknown conversation read is harmless', () async {
      await db.conversationsDao.markChatRead('never-seen@example.org');
      expect(await db.conversationsDao.watchChats().first, isEmpty);
    });
  });
}
