// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/persistence/account/account_database.dart';

void main() {
  test(
    'the newest hundred room events retain tie order and expire independently',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final at = DateTime(2026);
      final dao = db.roomsDao;
      await dao.recordRoomActivity('a', [
        for (var i = 0; i < 101; i++)
          RoomActivity(RoomActivityKind.online, at, name: '$i'),
        RoomActivity(
          RoomActivityKind.left,
          at.subtract(const Duration(days: 1)),
        ),
      ]);
      await dao.recordRoomActivity('b', [
        RoomActivity(RoomActivityKind.joined, at.add(const Duration(days: 1))),
      ]);
      await dao.expireActivity(at);
      final events = await dao.watchRoomActivity('a').first;
      expect(events.map((e) => e.name), [for (var i = 1; i <= 100; i++) '$i']);
      await dao.expireActivity(at.add(const Duration(milliseconds: 1)));
      expect(await dao.watchRoomActivity('a').first, isEmpty);
      expect(await dao.watchRoomActivity('b').first, hasLength(1));
    },
  );
}
