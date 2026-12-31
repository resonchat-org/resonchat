// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';
import 'package:resonchat/protocols/xmpp/chat/message_archive.dart';

class _Manager extends MessageArchiveManagementManager {
  final replies = <Object>[];
  final queries =
      <
        ({
          JID archive,
          JID? peer,
          DateTime? start,
          DateTime? end,
          String? before,
          String? after,
          int? size,
        })
      >[];

  @override
  Future<Result<MAMError, MamQueryResult>> requestMessages(
    JID archive, {
    JID? withJid,
    DateTime? start,
    DateTime? end,
    String? rsmAfter,
    String? rsmBefore,
    String? beforeId,
    String? afterId,
    List<String>? ids,
    int? pageSize,
    void Function(XmppEvent)? onResult,
  }) async {
    queries.add((
      archive: archive,
      peer: withJid,
      start: start,
      end: end,
      before: rsmBefore,
      after: rsmAfter,
      size: pageSize,
    ));
    return Result(replies.removeAt(0));
  }
}

void main() {
  final own = JID.fromString('me@example.org/phone');
  final chat = JID.fromString('chat@example.org/nick');
  final now = DateTime.utc(2026, 5, 1);
  const count = HistorySyncSetting(
    mode: HistorySyncMode.count,
    count: 75,
    days: 1,
  );
  const days = HistorySyncSetting(
    mode: HistorySyncMode.days,
    count: 50,
    days: 7,
  );
  const first = MamQueryResult(
    count: 50,
    complete: false,
    first: 'a',
    last: 'b',
  );
  const second = MamQueryResult(
    count: 25,
    complete: false,
    first: 'c',
    last: 'd',
  );
  late _Manager manager;
  late MessageArchive archive;
  late bool connected;
  setUp(() {
    manager = _Manager();
    connected = true;
    archive = MessageArchive(
      manager,
      own,
      accountAvailable: true,
      isCurrent: () => connected,
    );
  });

  test('discard in-flight pages and stop querying a replaced stream', () async {
    manager.replies.add(first);
    final pending = archive.pageHistory(days, now: now, room: chat);
    connected = false;
    expect(await pending, isNull);
    expect(await archive.fetchHistory(chat), isNull);
    expect(manager.queries, hasLength(1));
  });

  test('missing or future sync times start at the full window', () async {
    for (final start in [null, now.add(const Duration(days: 1))]) {
      manager.replies.add(const MamQueryResult(count: 0, complete: true));
      await archive.pageHistory(days, now: now, start: start, afterId: 'old');
      expect(manager.queries.last.start, now.subtract(const Duration(days: 7)));
      expect(manager.queries.last.after, isNull);
    }
  });

  test('a stalled first page cannot advance the sync time', () async {
    for (final last in [null, '', 'old']) {
      manager.replies.add(
        MamQueryResult(count: 1, complete: false, last: last),
      );
      expect(
        await archive.pageHistory(days, now: now, start: now, afterId: 'old'),
        isNull,
      );
    }
  });

  test('room archive remains available without account MAM', () async {
    final rooms = MessageArchive(
      manager,
      own,
      accountAvailable: false,
      isCurrent: () => connected,
    );
    expect(await rooms.fetchHistory(chat), isNull);
    expect(await rooms.pageHistory(count, now: now), isNull);
    manager.replies.add(first);
    expect(await rooms.fetchHistory(chat, group: true), 50);
    expect(manager.queries.single.archive, chat.toBare());
    expect(manager.queries.single.peer, isNull);
  });

  test(
    'direct history uses exclusive end until a cursor is available',
    () async {
      manager.replies.addAll([first, second]);
      final page = await archive.fetchOlderHistory(
        chat,
        group: false,
        end: now,
      );
      expect(page, (count: 50, complete: false, first: 'a'));
      final query = manager.queries.single;
      expect(query.archive, own.toBare());
      expect(query.peer, chat.toBare());
      expect(query.end, now.subtract(const Duration(milliseconds: 1)));
      await archive.fetchOlderHistory(
        chat,
        group: false,
        end: now,
        beforeId: page!.first,
      );
      expect(manager.queries.last.before, 'a');
      expect(manager.queries.last.end, isNull);
    },
  );

  test(
    'backwards paging keeps newest id and respects remaining count',
    () async {
      manager.replies.addAll([first, second]);
      expect(await archive.pageHistory(count, now: now), (
        count: 75,
        lastId: 'b',
        throughNow: true,
      ));
      expect(manager.queries.map((q) => (q.before, q.after, q.size)), [
        ('', null, 50),
        ('a', null, 25),
      ]);
    },
  );

  test('forward paging resumes after the newest successful page', () async {
    manager.replies.addAll([first, UnknownMAMError()]);
    expect(await archive.pageHistory(count, now: now, afterId: 'old'), (
      count: 50,
      lastId: 'b',
      throughNow: false,
    ));
    expect(manager.queries.map((q) => (q.before, q.after, q.size)), [
      (null, 'old', 50),
      (null, 'b', 25),
    ]);
    manager.replies.add(UnknownMAMError());
    expect(await archive.pageHistory(count, now: now), isNull);
  });

  test(
    'a failed backwards page cannot commit the newest id across a gap',
    () async {
      manager.replies.addAll([first, UnknownMAMError()]);
      expect(await archive.pageHistory(count, now: now), isNull);
      expect(manager.queries.map((q) => q.before), ['', 'a']);
    },
  );

  test(
    'expired cursor starts at day boundary and repeated id stops paging',
    () async {
      final boundary = now.subtract(const Duration(days: 7));
      manager.replies.addAll([first, first]);
      await archive.pageHistory(
        days,
        now: now,
        start: boundary,
        afterId: 'old',
      );
      expect(manager.queries.map((q) => (q.start, q.after, q.before)), [
        (boundary, null, null),
        (null, 'b', null),
      ]);
    },
  );

  test('an empty page retains only a cursor within the sync window', () async {
    const empty = MamQueryResult(count: 0, complete: true);
    manager.replies.addAll([empty, empty]);
    for (final age in [8, 1]) {
      final result = await archive.pageHistory(
        days,
        now: now,
        start: now.subtract(Duration(days: age)),
        afterId: 'old',
      );
      expect(result?.lastId, age == 1 ? 'old' : null);
    }
  });

  test(
    'cyclic pages cannot rewind the cursor or double-count history',
    () async {
      manager.replies.addAll([first, second, first]);
      expect(await archive.pageHistory(days, now: now), (
        count: 75,
        lastId: 'd',
        throughNow: false,
      ));
      expect(manager.queries, hasLength(3));
    },
  );

  test('recent cursor overrides timestamp and complete stops paging', () async {
    manager.replies.add(
      const MamQueryResult(count: 1, complete: true, last: 'new'),
    );
    expect(
      await archive.pageHistory(days, now: now, start: now, afterId: 'old'),
      (count: 1, lastId: 'new', throughNow: true),
    );
    expect(manager.queries.single.start, isNull);
    expect(manager.queries.single.after, 'old');
  });
}
