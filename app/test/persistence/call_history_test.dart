// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/call_history.dart';
import 'package:resonchat/persistence/database.dart';

import '../domain/calls/call_fixture.dart';

void main() {
  test('corrupt history entries do not hide valid calls', () {
    expect(CallHistoryEntry.decode('not json'), isEmpty);
    final history = CallHistoryEntry.decode(
      '[null,{},{"id":"","at":1,"in":false},'
      '{"id":"future","at":8640000000000001,"in":true},'
      '{"id":"b","at":2,"in":true,"duration":-1},'
      '{"id":"a","at":1,"in":false}]',
    );
    expect(history.map((entry) => entry.id), ['a', 'b']);
    expect(history.last.duration, isNull);
  });

  group('recordCall', _recordCallTests);
}

void _recordCallTests() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a late call cannot evict more recent calls at the limit', () async {
    final old = TestCall('a')..endedAt = DateTime.now();
    final recent = [
      for (int i = 1; i <= 100; i++)
        CallHistoryEntry(
          id: 'recent-$i',
          date: old.started.add(Duration(minutes: i)),
          incoming: false,
          video: false,
        ),
    ];
    await db.setMetaValue('calls:${old.room}', jsonEncode(recent));
    await db.recordCall(old);
    expect(
      (await db.watchCalls(old.room).first).map((c) => c.id),
      recent.map((c) => c.id),
    );
  });

  test('an active call does not appear in history', () async {
    final call = TestCall('a')..connectedAt = DateTime.now();
    await db.recordCall(call);
    expect(await db.watchCalls(call.room).first, isEmpty);
  });

  test('a backward clock jump cannot produce a negative duration', () async {
    final call = TestCall('a')
      ..connectedAt = DateTime(2026, 1, 2)
      ..endedAt = DateTime(2026, 1, 1);
    await db.recordCall(call);
    expect((await db.watchCalls(call.room).first).single.duration, 0);
  });

  test(
    'replaying a call replaces the same id without touching other rooms',
    () async {
      final call = TestCall('a')
        ..connectedAt = DateTime(2026)
        ..endedAt = DateTime(2026);
      await db.recordCall(call);
      call.endedAt = call.connectedAt!.add(const Duration(seconds: 42));
      await db.recordCall(call);
      expect((await db.watchCalls(call.room).first).single.duration, 42);
      expect(await db.watchCalls('another').first, isEmpty);
    },
  );
}
