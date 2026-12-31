// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Storage behaviour that the chat UI depends on: stanza-id dedup
// (carbons must not double-insert) and XEP-0184 delivery receipts.

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';

void main() {
  late AccountDatabase db;

  /// Fixed clock: drift stores DateTime at second precision and returns
  /// local-time values, so tests must not rely on sub-second ordering
  /// or a UTC/local distinction.
  DateTime clock(int offsetSeconds) =>
      DateTime(2026).add(Duration(seconds: offsetSeconds));

  setUp(() => db = AccountDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> seedOutgoing(String stanzaId) async {
    await db.conversationsDao.upsertChat('bob@example.org');
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('me'),
        stanzaId: Value(stanzaId),
        body: const Value('hi'),
        incoming: const Value(false),
      ),
    );
  }

  test('insertMessage bumps the chat activity timestamp', () async {
    await db.conversationsDao.upsertChat('bob@example.org', at: clock(0));
    await XmppMessageStore(db).insertMessage(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('me'),
        body: const Value('hello'),
        timestamp: Value(clock(60)),
        incoming: const Value(false),
      ),
    );
    final after =
        (await db.conversationsDao.watchChats().first).single.lastActivity;
    expect(after, clock(60));
  });

  test('importing older history does not regress the chat activity', () async {
    await db.conversationsDao.upsertChat('bob@example.org', at: clock(100));
    final messages = XmppMessageStore(db);
    await messages.insertMessage(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('me'),
        body: const Value('newer'),
        timestamp: Value(clock(200)),
        incoming: const Value(false),
      ),
    );
    await messages.insertMessage(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('bob@example.org'),
        body: const Value('old history'),
        timestamp: Value(clock(50)),
        incoming: const Value(true),
      ),
    );
    final after =
        (await db.conversationsDao.watchChats().first).single.lastActivity;
    expect(after, clock(200));
  });

  test('findByStanzaId detects an already-stored message', () async {
    await seedOutgoing('stanza-1');
    expect(
      await db.messagesDao.findByStanzaId('bob@example.org', 'stanza-1'),
      isNotNull,
    );
    expect(
      await db.messagesDao.findByStanzaId('bob@example.org', 'stanza-2'),
      isNull,
    );
  });

  test('findByStanzaId ignores empty ids', () async {
    await seedOutgoing('');
    expect(await db.messagesDao.findByStanzaId('bob@example.org', ''), isNull);
  });

  test('an empty protocol ID cannot mutate unrelated outgoing rows', () async {
    const chat = 'bob@example.org';
    await db.conversationsDao.upsertChat(chat);
    await db.messagesDao.insertMessageRow(
      const MessagesCompanion(
        chatJid: Value(chat),
        sender: Value('me'),
        body: Value('local'),
        incoming: Value(false),
        sendStatus: Value(MessageSendStatus.send),
      ),
    );
    expect(await db.messagesDao.markDelivered(chat, ''), 0);
    expect(await db.messagesDao.updateOutgoingBody(chat, '', 'other'), 0);
    expect(
      (await db.messagesDao.watchMessages(chat).first).single.body,
      'local',
    );
  });

  test('markDelivered only touches our own outgoing messages', () async {
    await db.conversationsDao.upsertChat('bob@example.org');
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('me'),
        stanzaId: const Value('out-1'),
        body: const Value('sent'),
        incoming: const Value(false),
        // On the wire (after socket write); default 0 is STATUS_RECEIVED.
        sendStatus: const Value(MessageSendStatus.send),
      ),
    );
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('bob@example.org/laptop'),
        stanzaId: const Value('in-1'),
        body: const Value('received'),
        incoming: const Value(true),
      ),
    );

    expect(await db.messagesDao.markDelivered('bob@example.org', 'out-1'), 1);
    expect(await db.messagesDao.markDelivered('bob@example.org', 'in-1'), 0);
    expect(await db.messagesDao.markDelivered('bob@example.org', 'missing'), 0);

    final rows = await db.messagesDao.watchMessages('bob@example.org').first;
    final byBody = {for (final r in rows) r.body: r};
    expect(byBody['sent']!.sendStatus, MessageSendStatus.sendReceived);
    expect(byBody['received']!.sendStatus, MessageSendStatus.received);
  });

  test('updateEncMode rewrites only our own outgoing row', () async {
    await seedOutgoing('out-1');
    await db.messagesDao.insertMessageRow(
      MessagesCompanion(
        chatJid: const Value('bob@example.org'),
        sender: const Value('bob@example.org'),
        stanzaId: const Value('out-1'),
        body: const Value('theirs'),
        incoming: const Value(true),
      ),
    );

    // The row is queued with the track the composer was set to; the track
    // resolution that follows can substitute a different one.
    expect(
      await db.messagesDao.updateEncMode('bob@example.org', 'out-1', 'pq'),
      1,
    );
    expect(
      await db.messagesDao.updateEncMode('bob@example.org', 'missing', 'pq'),
      0,
    );

    final rows = await db.messagesDao.watchMessages('bob@example.org').first;
    final byBody = {for (final r in rows) r.body: r};
    expect(byBody['hi']!.encMode, 'pq');
    expect(
      byBody['theirs']!.encMode,
      isNot('pq'),
      reason: 'an inbound message must not be rewritten',
    );
  });

  test('messages stream is ordered oldest first', () async {
    await db.conversationsDao.upsertChat('bob@example.org', at: clock(0));
    for (final (i, body) in ['a', 'b', 'c'].indexed) {
      await db.messagesDao.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value('bob@example.org'),
          sender: const Value('me'),
          body: Value(body),
          timestamp: Value(clock(10 + i)),
          incoming: const Value(false),
        ),
      );
    }
    final rows = await db.messagesDao.watchMessages('bob@example.org').first;
    expect(rows.map((r) => r.body), ['a', 'b', 'c']);
  });

  test('same-second messages keep insertion order', () async {
    await db.conversationsDao.upsertChat('bob@example.org', at: clock(0));
    for (final body in ['first', 'second', 'third']) {
      await db.messagesDao.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value('bob@example.org'),
          sender: const Value('me'),
          body: Value(body),
          timestamp: Value(clock(10)),
          incoming: const Value(false),
        ),
      );
    }
    final rows = await db.messagesDao.watchMessages('bob@example.org').first;
    expect(rows.map((r) => r.body), ['first', 'second', 'third']);
  });

  test(
    'a group marker covers only its room ID; every member must read',
    () async {
      await db.conversationsDao.upsertChat(
        'room@conference.example',
        isGroup: true,
      );
      Future<void> outgoing(String id, int seconds) {
        return db.messagesDao.insertMessageRow(
          MessagesCompanion(
            chatJid: const Value('room@conference.example'),
            sender: const Value('me'),
            stanzaId: Value(id),
            roomStanzaId: Value('room-$id'),
            sendStatus: const Value(MessageSendStatus.sendReceived),
            body: Value(id),
            timestamp: Value(clock(seconds)),
            incoming: const Value(false),
          ),
        );
      }

      await outgoing('room-marked', 10); // Collides with the next room ID.
      await outgoing('marked', 20);
      await outgoing('later', 20);
      const chat = 'room@conference.example';
      final target = (await db.messagesDao.groupMarkerTarget(
        chat,
        'room-marked',
      ))!;
      expect(await db.messagesDao.groupMarkerTarget(chat, 'marked'), isNull);
      Future<void> read(String reader, {Set<String>? members}) => db.messagesDao
          .noteGroupRead(target: target, readerJid: reader, audience: members);
      await Future.wait([read('Ada@Example.org'), read('bob@example.org')]);
      expect(
        (await db.messagesDao.messageById(target.id))!.sendStatus,
        MessageSendStatus.sendReceived,
      );
      await read(
        'bob@example.org',
        members: {'ada@example.org', 'bob@example.org'},
      );
      await read('ada@example.org', members: {'someone-else@example.org'});
      expect(
        (await db.messagesDao.messageById(target.id))!.sendStatus,
        MessageSendStatus.sendDisplayed,
      );
      final rows = await (db.select(
        db.messages,
      )..orderBy([(m) => OrderingTerm.asc(m.id)])).get();
      expect(rows.map((m) => m.readBy).toList(), [
        '[]',
        '["ada@example.org","bob@example.org"]',
        '[]',
      ]);
    },
  );

  test(
    'room stanza id fills an empty column and leaves a stored one',
    () async {
      await db.conversationsDao.upsertChat(
        'room@conference.example',
        isGroup: true,
      );
      await db.messagesDao.insertMessageRow(
        const MessagesCompanion(
          chatJid: Value('room@conference.example'),
          sender: Value('me'),
          stanzaId: Value('origin-1'),
          mucRoute: Value(publicRoomRoute),
          body: Value('hi'),
          incoming: Value(false),
        ),
      );
      await db.messagesDao.setRoomStanzaId(
        'room@conference.example',
        'origin-1',
        'room-a',
      );
      await db.messagesDao.setRoomStanzaId(
        'room@conference.example',
        'origin-1',
        'room-b',
      );
      final row = await db.messagesDao.messageWithStanzaId(
        'room@conference.example',
        'origin-1',
      );
      expect(row?.roomStanzaId, 'room-a');
    },
  );

  test('manual mark unread sets a badge and markChatRead clears it', () async {
    await db.conversationsDao.upsertChat('bob@example.org');
    await db.conversationsDao.markChatRead('bob@example.org');
    await db.conversationsDao.markChatManuallyUnread('bob@example.org');
    expect(
      (await db.conversationsDao.getChat('bob@example.org'))!.unreadCount,
      1,
    );
    // A second manual mark keeps the existing count untouched.
    await db.conversationsDao.markChatManuallyUnread('bob@example.org');
    expect(
      (await db.conversationsDao.getChat('bob@example.org'))!.unreadCount,
      1,
    );
    await db.conversationsDao.markChatRead('bob@example.org');
    expect(
      (await db.conversationsDao.getChat('bob@example.org'))!.unreadCount,
      0,
    );
  });
}
