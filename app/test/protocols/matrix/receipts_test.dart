// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';

import 'session_fixture.dart';

void main() {
  test('Matrix loads shared privacy settings before sync and stays offline during lifecycle changes', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    final prefs = GlobalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    addTearDown(prefs.close);
    final session = createMatrixSession(
      const StoredAccount(id: 'm', config: MatrixConfig('@alice:example.org')),
      db,
      ConversationVisibility(),
    );
    addTearDown(session.dispose);
    for (final setting in [
      StatusSharing.readReceipts,
      StatusSharing.presence,
      StatusSharing.typing,
    ]) {
      await setting.write(prefs, false);
    }
    await session.loadSharing(prefs);
    expect(session.client.receiptsPublicByDefault, isFalse);
    expect(session.sendTypingNotifications, isFalse);
    expect(session.client.syncPresence, mx.PresenceType.offline);
    await session.setAway(true);
    await session.setAway(false);
    expect(session.client.syncPresence, mx.PresenceType.offline);
    await session.setSharing(StatusSharing.readReceipts, true);
    expect(session.client.receiptsPublicByDefault, isTrue);
    expect(session.sendTypingNotifications, isFalse);
    await session.setSharing(StatusSharing.presence, true);
    await session.setAway(true);
    expect(session.client.syncPresence, mx.PresenceType.unavailable);
    await session.setAway(false);
    expect(session.client.syncPresence, isNull);
  });

  test(
    'Matrix read markers cover older messages in their own timeline only',
    () {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final client = mx.Client(
        'receipts',
        database: mx.MatrixSdkDatabase('receipts', DriftMatrixStore(db)),
      )..userID = const mx.UserId('@self:test');
      addTearDown(client.dispose);
      final room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
      mx.Event event(int n, {bool thread = false, bool mine = true}) =>
          mx.Event(
            eventId: mx.EventId('\$e$n'),
            type: mx.EventTypes.Message,
            originServerTs: DateTime.utc(2026, 1, 1, 0, n),
            senderId: mine ? client.userID! : const mx.UserId('@other:test'),
            room: room,
            content: {
              'msgtype': 'm.text',
              'body': 'test',
              if (thread)
                'm.relates_to': {'rel_type': 'm.thread', 'event_id': r'$root'},
            },
          );
      final events = [
        event(5),
        event(4, mine: false),
        event(3, thread: true),
        event(2),
        event(1, thread: true),
      ];
      mx.LatestReceiptStateData marker(int n) =>
          mx.LatestReceiptStateData(mx.EventId('\$e$n'), 123);
      room.receiptState.global.otherUsers.addAll({
        '@reader:test': marker(4),
        '@blocked:test': marker(5),
      });
      room.receiptState.mainThread = mx.LatestReceiptStateForTimeline.empty()
        ..otherUsers['@main:test'] = marker(2);
      room.receiptState.byThread[r'$root'] =
          mx.LatestReceiptStateForTimeline.empty()
            ..otherUsers['@thread:test'] = marker(3);
      final rows = matrixReaders(events, room, (id) => id == '@blocked:test');
      expect(rows.keys, unorderedEquals([r'$e3', r'$e2', r'$e1']));
      expect(rows[r'$e3'], {'@reader:test', '@thread:test'});
      expect(rows[r'$e2'], {'@reader:test', '@main:test'});
      expect(rows[r'$e1'], rows[r'$e3']);
    },
  );
}
