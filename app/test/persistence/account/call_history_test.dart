// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/account/account_database.dart';

import '../../domain/calls/call_fixture.dart';

void main() {
  group('recordCall', _recordCallTests);
}

void _recordCallTests() {
  late AccountDatabase db;
  setUp(() => db = AccountDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a late call cannot evict more recent calls at the limit', () async {
    final old = TestCall('a')..endedAt = DateTime.now();
    final recent = [
      for (int i = 1; i <= 100; i++)
        CallRecord(
          room: old.room,
          id: 'recent-$i',
          started: old.started.add(Duration(minutes: i)).millisecondsSinceEpoch,
          incoming: false,
          video: false,
        ),
    ];
    await db.batch((b) => b.insertAll(db.callRecords, recent));
    await db.callsDao.recordCall(old);
    expect(
      (await db.callsDao.watchCalls(old.room).first).map((c) => c.id),
      recent.map((c) => c.id),
    );
  });

  test('an active call does not appear in history', () async {
    final call = TestCall('a')..connectedAt = DateTime.now();
    await db.callsDao.recordCall(call);
    expect(await db.callsDao.watchCalls(call.room).first, isEmpty);
  });

  test('a backward clock jump cannot produce a negative duration', () async {
    final call = TestCall('a')
      ..connectedAt = DateTime(2026, 1, 2)
      ..endedAt = DateTime(2026, 1, 1);
    await db.callsDao.recordCall(call);
    expect((await db.callsDao.watchCalls(call.room).first).single.duration, 0);
  });

  test(
    'replaying a call replaces the same id without touching other rooms',
    () async {
      final call = TestCall('a')
        ..connectedAt = DateTime(2026)
        ..endedAt = DateTime(2026);
      await db.callsDao.recordCall(call);
      call.endedAt = call.connectedAt!.add(const Duration(seconds: 42));
      await db.callsDao.recordCall(call);
      expect(
        (await db.callsDao.watchCalls(call.room).first).single.duration,
        42,
      );
      expect(await db.callsDao.watchCalls('another').first, isEmpty);
    },
  );
}
