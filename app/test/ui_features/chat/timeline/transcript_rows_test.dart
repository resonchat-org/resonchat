// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Transcript row indices must match what [ChatMessageList] builds.

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/call_history.dart';
import 'package:resonchat/protocols/xmpp/timeline.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_rows.dart';
import 'package:resonchat/ui_features/chats/unread.dart';

void main() {
  late AccountDatabase db;

  setUp(() => db = AccountDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  DateTime at(int minute) =>
      DateTime(2026, 1, 1).add(Duration(minutes: minute));

  Future<void> seed(
    String id,
    int minute, {
    bool incoming = true,
    String? body,
    String replyTo = '',
    DateTime? day,
  }) async {
    await db.conversationsDao.upsertChat('peer@example.org');
    final ts = day ?? at(minute);
    await db.messagesDao.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: 'peer@example.org',
        sender: incoming ? 'peer@example.org/x' : 'me',
        stanzaId: Value(id),
        body: body ?? 'body $id',
        replyTo: Value(replyTo),
        incoming: incoming,
        timestamp: Value(ts),
      ),
    );
  }

  Future<List<ChatMessage>> messages() => db.messagesDao
      .watchMessages('peer@example.org')
      .first
      .then((rows) => rows.map(mapXmppMessage).toList());

  test(
    'a thread resolves outside replies without adding them to its rows',
    () async {
      await seed('outside', 1);
      await seed('inside', 2);
      final list = await messages();
      final thread = Transcript(
        (
          messages: list,
          thread: 'root',
          history: const [],
          activities: const [],
          readAt: null,
          unreadCount: 0,
          loadingOlder: false,
        ),
        [list.last],
      );
      expect(thread.locate('outside').index, isNull);
      expect(thread.messageForFocus('outside'), list.first);
      expect(thread.quotedById['outside'], list.first);
      expect(thread.messageForFocus('inside'), list.last);
      expect(thread.locate('inside').index, 1);
      expect(thread.messagesInViewport([0, 1]), [list.last]);
    },
  );

  test('only the unfiltered end covers trailing messages; same-second divider is exact', () async {
    await seed('first', 1);
    await seed('second', 1);
    await seed('last', 2);
    final list = await messages();
    Transcript snapshot({String? thread}) => Transcript(
      (
        messages: list,
        thread: thread,
        history: const [],
        activities: const [],
        readAt: at(1),
        unreadCount: 2,
        loadingOlder: false,
      ),
      list.take(2).toList(),
      readId: int.parse(list.first.id),
    );
    final thread = snapshot(thread: 'locked');
    expect(thread.rows[thread.unreadIndex! + 1].message, list[1]);
    expect(thread.readThrough((atEnd: true, indices: [0])), list[1]);
    expect(snapshot().readThrough((atEnd: true, indices: [0])), list.last);
    expect(snapshot().readThrough((atEnd: false, indices: [0])), list[1]);
    expect(thread.readThrough((atEnd: false, indices: [1])), isNull);
    expect(thread.readThrough((atEnd: false, indices: [1, 2])), list.first);
    expect(thread.messagesInViewport([0, 1, 2]), [list[1], list.first]);
    expect(thread.messagesInViewport([1]), isEmpty);
  });

  test('quotes prefer IDs and require a unique text match', () async {
    await seed('', 1, incoming: false, body: ' First \nSecond');
    await seed('other', 2, body: 'Different');
    await seed('plain', 3);
    await seed('again', 4, body: 'First\nSecond');
    await seed('ambiguous', 5);
    await seed('linked', 6, replyTo: 'other');
    final list = await messages();
    final transcript = Transcript((
      messages: list,
      thread: null,
      history: const [],
      activities: const [],
      readAt: null,
      unreadCount: 0,
      loadingOlder: false,
    ), list);
    const quote = 'First\r\nSecond';
    final anchor = transcript.replyAnchor(list[2], quote);
    expect(transcript.messageForFocus(anchor), list.first);
    expect(transcript.replyAnchor(list[2], 'First'), isEmpty);
    expect(transcript.replyAnchor(list[2], 'body plain'), isEmpty);
    expect(transcript.replyAnchor(list[4], quote), isEmpty);
    expect(transcript.replyAnchor(list.last, 'body plain'), 'other');
  });

  test('keys survive history, repeated events and unread changes', () async {
    await seed('m1', 3);
    Transcript snapshot(List<ChatMessage> list, DateTime readAt) => Transcript((
      messages: list,
      thread: null,
      history: [
        CallHistoryEntry(
          id: list.last.id,
          date: at(4),
          incoming: true,
          video: false,
        ),
      ],
      activities: [
        RoomActivity(RoomActivityKind.joined, at(2)),
        RoomActivity(RoomActivityKind.joined, at(2)),
      ],
      readAt: readAt,
      unreadCount: 0,
      loadingOlder: false,
    ), list);
    final before = snapshot(await messages(), at(1));
    final unread = before.unreadIndex!;
    await seed('older', 0);
    final after = snapshot(await messages(), at(5));
    expect(after.unreadIndex, isNull);
    for (final (i, row) in before.rows.indexed) {
      final key = before.keyAt(before.rows.length - 1 - i);
      expect(before.indexOf(key), before.rows.length - 1 - i);
      final index = after.indexOf(key);
      if (i == unread) {
        expect(index, isNull);
      } else {
        expect(after.rows.reversed.elementAt(index!).identity, row.identity);
      }
    }
    expect(after.quotedById['m1'], after.messages.last);
  });

  test(
    'room events share the transcript without changing unread anchors',
    () async {
      await seed('m', 3);
      final entries = [
        RoomActivity(RoomActivityKind.joined, at(1)),
        RoomActivity(RoomActivityKind.left, at(1440)),
      ];
      final rows = buildTranscriptRows(
        await messages(),
        activities: entries,
        history: [
          CallHistoryEntry(id: 'c', date: at(2), incoming: true, video: false),
        ],
        readAt: at(0),
        unreadCount: 1,
      );
      expect(rows[1].activity, entries.first);
      expect(rows[2].call?.id, 'c');
      expect(unreadDividerIndexIn(rows), 3);
      expect(focusRowIndexIn(rows, 'm'), 4);
      expect(rows[5].kind, TranscriptRowKind.date);
      expect(rows.last.activity, entries.last);
      expect(buildTranscriptRows([], activities: entries).length, 4);
    },
  );

  test(
    'XMPP logs distinguish occupancy from membership after a second batch',
    () async {
      const room = 'room@example.org';
      await db.roomsDao.recordRoomActivity(room, [
        for (final kind in [
          RoomActivityKind.online,
          RoomActivityKind.offline,
          RoomActivityKind.joined,
          RoomActivityKind.left,
        ])
          RoomActivity(kind, at(0)),
      ]);
      await db.roomsDao.recordRoomActivity(room, [
        RoomActivity(RoomActivityKind.member, at(1)),
      ]);
      final events = await db.roomsDao.watchRoomActivity(room).first;
      expect(events.map((e) => e.kind), [
        RoomActivityKind.online,
        RoomActivityKind.offline,
        RoomActivityKind.joined,
        RoomActivityKind.left,
        RoomActivityKind.member,
      ]);
    },
  );

  test(
    'a simultaneous join and admin grant stay in order in the transcript',
    () async {
      const room = 'room@example.org';
      await db.roomsDao.recordRoomActivity(room, [
        RoomActivity(RoomActivityKind.joined, at(1), name: 'Alice'),
        RoomActivity(RoomActivityKind.admin, at(1), name: 'Alice'),
      ]);
      final events = await db.roomsDao.watchRoomActivity(room).first;
      final rows = buildTranscriptRows([], activities: events);
      expect(rows.map((row) => row.activity?.kind).nonNulls, [
        RoomActivityKind.joined,
        RoomActivityKind.admin,
      ]);
    },
  );

  test(
    'room activity is bounded, expires and clears even without messages',
    () async {
      const room = 'room@example.org';
      for (var i = 0; i < 101; i++) {
        await db.roomsDao.recordRoomActivity(room, [
          RoomActivity(RoomActivityKind.joined, at(i), name: 'nick$i'),
        ]);
      }
      final events = await db.roomsDao.watchRoomActivity(room).first;
      expect(events, hasLength(100));
      expect(events.first.name, 'nick1');
      await db.messagesDao.expireMessagesOlderThan(at(100));
      expect(
        (await db.roomsDao.watchRoomActivity(room).first).single.name,
        'nick100',
      );
      await db.messagesDao.clearChatMessages(room);
      expect(await db.roomsDao.watchRoomActivity(room).first, isEmpty);
    },
  );

  test(
    'call rows share dates and indices with focus and unread jumps',
    () async {
      await seed('m1', 1);
      await seed('m2', 3);
      final history = [
        for (final minute in [2, 1440])
          CallHistoryEntry(
            id: 'call-$minute',
            date: at(minute),
            incoming: true,
            video: false,
          ),
      ];
      final rows = buildTranscriptRows(
        await messages(),
        history: history,
        readAt: at(1),
        unreadCount: 1,
      );
      expect(unreadDividerIndexIn(rows), 3);
      expect(focusRowIndexIn(rows, 'm2'), 4);
      expect(rows[2].call, history.first);
      expect(rows[5].kind, TranscriptRowKind.date);
      expect(rows[6].call, history.last);
      expect(buildTranscriptRows([], history: history).length, 4);
    },
  );

  test('date then message; focus index is the message row', () async {
    await seed('m1', 1);
    await seed('m2', 2);
    final list = await messages();
    final rows = buildTranscriptRows(list);
    expect(rows.map((r) => r.kind).toList(), [
      TranscriptRowKind.date,
      TranscriptRowKind.message,
      TranscriptRowKind.message,
    ]);
    expect(focusRowIndexIn(rows, 'm1'), 1);
    expect(focusRowIndexIn(rows, 'm2'), 2);
    expect(unreadDividerIndexIn(rows), isNull);
  });

  test('unread divider sits before the first unread message', () async {
    await seed('m1', 1);
    await seed('m2', 2);
    await seed('m3', 3);
    final list = await messages();
    final rows = buildTranscriptRows(
      list,
      readAt: at(1).add(const Duration(seconds: 30)),
    );
    expect(rows.map((r) => r.kind).toList(), [
      TranscriptRowKind.date,
      TranscriptRowKind.message, // m1 read
      TranscriptRowKind.unread,
      TranscriptRowKind.message, // m2
      TranscriptRowKind.message, // m3
    ]);
    expect(unreadDividerIndexIn(rows), 2);
    expect(focusRowIndexIn(rows, 'm2'), 3);
    expect(firstUnreadId(list, at(1).add(const Duration(seconds: 30))), 'm2');
  });

  test('loading spinner is index 0 when present', () async {
    await seed('m1', 1);
    final list = await messages();
    final rows = buildTranscriptRows(list, loadingOlder: true);
    expect(rows.first.kind, TranscriptRowKind.loadingOlder);
    expect(focusRowIndexIn(rows, 'm1'), 2); // spinner, date, message
  });

  test('new calendar day inserts another date row', () async {
    await seed('m1', 1, day: DateTime(2026, 1, 1, 10));
    await seed('m2', 2, day: DateTime(2026, 1, 2, 10));
    final list = await messages();
    final rows = buildTranscriptRows(list);
    expect(rows.map((r) => r.kind).toList(), [
      TranscriptRowKind.date,
      TranscriptRowKind.message,
      TranscriptRowKind.date,
      TranscriptRowKind.message,
    ]);
    expect(focusRowIndexIn(rows, 'm2'), 3);
  });
}
