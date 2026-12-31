// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';

void main() {
  late AccountDatabase db;
  late OutboxDao dao;
  setUp(() {
    db = AccountDatabase(NativeDatabase.memory());
    dao = db.outboxDao;
  });
  tearDown(() => db.close());

  OutgoingJob schedule(String token) => outgoingJob(
    'a',
    token,
    'scheduled',
  ).copyWith(scheduledAt: const Value(123));

  test(
    'an identical replacement invalidates the previous review snapshot',
    () async {
      await dao.replaceScheduled('a', null, [
        schedule('1'),
      ], allowCleared: false);
      final first = (await dao.activeSchedules()).single;
      expect(
        await dao.isCurrent(first.copyWith(body: 'another task')),
        isFalse,
      );
      await dao.replaceScheduled('a', first, [first], allowCleared: false);
      expect(await dao.isCurrent(first), isFalse);
      await expectLater(
        dao.replaceScheduled('a', first, [], allowCleared: false),
        throwsStateError,
      );
      await dao.remove('a', '1');
      expect((await dao.activeSchedules()).single.token, '1');
      expect(await dao.hasPending('a'), isFalse);
    },
  );

  test('handoff cannot consume a different or replaced job', () async {
    final job = outgoingJob('a', '1', 'text');
    await dao.enqueue(job);
    final first = (await dao.pending('a')).single;
    await expectLater(dao.handoff('b', '1', expected: first), throwsStateError);
    await dao.remove('a', '1');
    await dao.enqueue(job);
    await expectLater(dao.handoff('a', '1', expected: first), throwsStateError);
    expect((await dao.pending('a')).single.position, isNot(first.position));
  });

  test('a collision rolls back the entire recurring replacement', () async {
    await dao.replaceScheduled('a', null, [schedule('1')], allowCleared: false);
    final first = (await dao.activeSchedules()).single;
    await expectLater(
      dao.replaceScheduled('a', first, [
        schedule('2'),
        schedule('2'),
      ], allowCleared: false),
      throwsA(isA<SqliteException>()),
    );
    expect(await dao.activeSchedules(), [first]);
  });

  test('clearing one chat removes its jobs and blobs without reordering other sends', () async {
    await Future.wait([
      for (final token in ['3', '2', '1'])
        dao.enqueue(
          outgoingJob(token == '2' ? 'a' : 'b', token, 'file', hasFile: true),
          bytes: [42],
        ),
    ]);
    await dao.replaceScheduled('a', null, [schedule('4')], allowCleared: false);
    final before = await dao.pending('b');
    await dao.clearOutbox('a');
    expect(await dao.pending(null), before);
    expect(before, hasLength(2));
    expect(await dao.activeSchedules(), isEmpty);
    expect(await dao.queuedFile('a', '2'), isNull);
    expect(await dao.queuedFile('b', '1'), [42]);
  });
}
