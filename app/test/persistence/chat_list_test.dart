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

import 'package:resonchat/persistence/database.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  DateTime clock(int seconds) => DateTime(2026).add(Duration(seconds: seconds));

  Future<void> touch(String jid, int at) => db.upsertChat(jid, at: clock(at));

  test(
    'pinning overrides activity and JID tie breaks until unpinned',
    () async {
      await touch('z@example.org', 10);
      await touch('a@example.org', 10);
      await touch('new@example.org', 20);
      Future<List<String>> order() async =>
          (await db.watchChats().first).map((c) => c.jid).toList();

      await db.setChatFlag('z@example.org', pinned: true);
      expect(await order(), [
        'z@example.org',
        'new@example.org',
        'a@example.org',
      ]);
      await db.setChatFlag('z@example.org', pinned: false);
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
    await db.setChatFlag(hidden, pinned: true);
    await db.setChatFlag(hidden, archived: true);
    expect((await db.watchChats().first).single.jid, kept);
    expect((await db.watchArchivedChats().first).single.jid, hidden);
    expect(
      (await db.watchChats(includeArchived: true).first).map((c) => c.jid),
      [hidden, kept],
    );

    await db.setChatFlag(kept, archived: true);
    expect(await db.watchChats().first, isEmpty);
    expect(await db.watchArchivedChats().first, hasLength(2));
  });

  group('mute', () {
    test('is stored per conversation', () async {
      await touch('a@example.org', 10);
      await touch('b@example.org', 10);
      await db.setChatFlag('a@example.org', muted: true);
      final rows = {
        for (final c in await db.watchChats().first) c.jid: c.muted,
      };
      expect(rows['a@example.org'], isTrue);
      expect(rows['b@example.org'], isFalse);
    });

    test('setting one flag leaves the others alone', () async {
      // A partial update must not reset the flags it does not mention: pinning a
      // muted conversation silently unmuting it would be a bug the user can
      // only notice by being surprised by a notification.
      await touch('a@example.org', 10);
      await db.setChatFlag('a@example.org', muted: true);
      await db.setChatFlag('a@example.org', pinned: true);
      final row = (await db.watchChats().first).single;
      expect(row.muted, isTrue);
      expect(row.pinned, isTrue);
    });

    test('a flag can be set before the conversation exists', () async {
      await db.setChatFlag('new@example.org', pinned: true);
      final row = (await db.watchChats().first).single;
      expect(row.jid, 'new@example.org');
      expect(row.pinned, isTrue);
    });
  });

  group('unread count', () {
    test('the inbox observes live arrivals and read markers but ignores older replay', () async {
      const jid = 'a@example.org';
      await touch(jid, 10);
      await db.markChatRead(jid, at: clock(10));
      await db.markChatUnread(jid, arrivedAt: clock(9));
      final inbox = StreamIterator(db.watchChats());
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
      await db.markChatUnread(
        jid,
        arrivedAt: clock(10).add(const Duration(milliseconds: 1)),
      );
      expect((await next()).unreadCount, 1);
      await db.markChatRead(jid, at: clock(11));
      final read = await next();
      expect(read.unreadCount, 0);
      expect(read.lastReadAt, clock(11));
    });

    test('concurrent arrivals increment independently', () async {
      const jid = 'a@example.org';
      await touch(jid, 10);
      await db.markChatRead(jid, at: clock(10));
      await Future.wait([
        db.markChatUnread(jid, arrivedAt: clock(11)),
        db.markChatUnread(jid, arrivedAt: clock(12)),
      ]);
      expect((await db.watchChats().first).single.unreadCount, 2);
    });

    test(
      'mark-read keeps messages that arrived after the leave marker',
      () async {
        // dispose → unawaited markRead: a message can land (and bump the
        // counter) before the SQL runs. Forcing unread to 0 would hide it.
        await touch('a@example.org', 10);
        await db.markChatRead('a@example.org', at: clock(1));
        await db.insertMessageRow(
          MessagesCompanion(
            chatJid: const Value('a@example.org'),
            sender: const Value('room@example.org/bob'),
            body: const Value('hey Alice'),
            incoming: const Value(true),
            timestamp: Value(clock(2)),
            mentionsMe: const Value(true),
          ),
        );
        await db.markChatUnread(
          'a@example.org',
          arrivedAt: clock(2),
          mentionsMe: true,
        );
        // Late mark-read with the *leave* time, not "now".
        await db.markChatRead('a@example.org', at: clock(1));
        final row = (await db.watchChats().first).single;
        expect(row.unreadCount, 1);
        expect(row.unreadMentions, 1);
      },
    );

    test('marking an unknown conversation read is harmless', () async {
      await db.markChatRead('never-seen@example.org');
      expect(await db.watchChats().first, isEmpty);
    });
  });
}
