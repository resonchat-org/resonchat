// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/account/account_database.dart';

void main() {
  late AccountDatabase db;

  setUp(() async {
    db = AccountDatabase(NativeDatabase.memory());
    await db.conversationsDao.upsertChat('a@example.org');
  });
  tearDown(() => db.close());

  Future<void> seed(
    String stanzaId, {
    required DateTime at,
    required int status,
  }) => db.messagesDao.insertMessageRow(
    MessagesCompanion.insert(
      chatJid: 'a@example.org',
      sender: 'me',
      stanzaId: Value(stanzaId),
      body: 'body $stanzaId',
      timestamp: Value(at),
      incoming: false,
      sendStatus: Value(status),
    ),
  );

  Future<int> statusOf(String stanzaId) async {
    final row =
        await (db.select(db.messages)..where(
              (m) =>
                  m.chatJid.equals('a@example.org') &
                  m.stanzaId.equals(stanzaId),
            ))
            .getSingle();
    return row.sendStatus;
  }

  test('session startup recovers even recent interrupted sends and accepts late receipts', () async {
    final now = DateTime.now();
    await seed('queued', at: now, status: MessageSendStatus.waiting);
    await seed('pending', at: now, status: MessageSendStatus.unsend);
    await seed('sent', at: now, status: MessageSendStatus.send);
    expect(await db.messagesDao.failInterruptedSends(), 2);
    expect(await statusOf('queued'), MessageSendStatus.sendFailed);
    expect(await statusOf('pending'), MessageSendStatus.sendFailed);
    expect(await statusOf('sent'), MessageSendStatus.send);
    expect(await db.messagesDao.failInterruptedSends(), 0);
    await db.messagesDao.markDelivered('a@example.org', 'pending');
    expect(await statusOf('pending'), MessageSendStatus.sendReceived);
  });

  test(
    'handed state only comes from waiting and late results cannot regress',
    () async {
      final now = DateTime.now();
      await seed('fresh', at: now, status: MessageSendStatus.waiting);
      expect(
        await db.messagesDao.updateSendStatus(
          'a@example.org',
          'fresh',
          MessageSendStatus.unsend,
        ),
        1,
      );
      expect(await statusOf('fresh'), MessageSendStatus.unsend);
      expect(
        await db.messagesDao.updateSendStatus(
          'a@example.org',
          'fresh',
          MessageSendStatus.send,
        ),
        1,
      );
      expect(await statusOf('fresh'), MessageSendStatus.send);
      // A delayed socket completion or ACK cannot move a confirmed row back to
      // "handed to stream"; a late explicit rejection is covered separately.
      expect(
        await db.messagesDao.updateSendStatus(
          'a@example.org',
          'fresh',
          MessageSendStatus.unsend,
        ),
        0,
      );
      expect(await statusOf('fresh'), MessageSendStatus.send);
    },
  );

  test(
    'explicit failure cannot be revived by a late send completion',
    () async {
      final now = DateTime.now();
      await seed('failed', at: now, status: MessageSendStatus.waiting);
      expect(
        await db.messagesDao.updateSendStatus(
          'a@example.org',
          'failed',
          MessageSendStatus.sendFailed,
          deliveryError: 'refused',
        ),
        1,
      );
      expect(
        await db.messagesDao.updateSendStatus(
          'a@example.org',
          'failed',
          MessageSendStatus.send,
        ),
        0,
      );
      expect(await statusOf('failed'), MessageSendStatus.sendFailed);
      // A receipt is positive evidence and may still promote it.
      expect(
        await db.messagesDao.updateSendStatus(
          'a@example.org',
          'failed',
          MessageSendStatus.sendReceived,
        ),
        1,
      );
      expect(await statusOf('failed'), MessageSendStatus.sendReceived);
    },
  );
}
