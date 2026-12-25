// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/database.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.upsertChat('a@example.org');
  });
  tearDown(() => db.close());

  Future<void> seed(
    String stanzaId, {
    required DateTime at,
    required int status,
  }) => db.insertMessageRow(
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
    expect(await db.failInterruptedSends(), 2);
    expect(await statusOf('queued'), MessageSendStatus.sendFailed);
    expect(await statusOf('pending'), MessageSendStatus.sendFailed);
    expect(await statusOf('sent'), MessageSendStatus.send);
    expect(await db.failInterruptedSends(), 0);
    await db.markDelivered('a@example.org', 'pending');
    expect(await statusOf('pending'), MessageSendStatus.sendReceived);
  });
}
