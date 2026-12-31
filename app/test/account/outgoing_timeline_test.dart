// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/outgoing_timeline.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';

void main() {
  test('a failed job does not mask later deliveries', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const id = 'room';
    await db.outboxDao.enqueue(outgoingJob(id, 'first', 'failed'));
    final job = (await db.outboxDao.pending(id)).single;
    await db.outboxDao.failPending(job);
    final later = ChatMessage(
      id: 'second',
      conversationId: id,
      sender: 'me',
      body: 'sent',
      timestamp: DateTime.fromMillisecondsSinceEpoch(job.queuedAt + 1),
      security: const MessageSecurity.plaintext(),
      incoming: false,
      sendStatus: MessageSendStatus.send,
    );
    final rows = await outgoingTimeline(
      db,
      id,
      Stream.value([later]),
      sender: 'me',
    ).first;
    expect(rows.first.sendStatus, MessageSendStatus.sendFailed);
    expect(rows.last, later);
    expect(await db.outboxDao.watchLastPending(id).first, isNull);
  });
  for (final matrix in [true, false]) {
    test(
      'queued text merges with its ${matrix ? 'Matrix' : 'XMPP'} echo exactly once',
      () async {
        final db = AccountDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        const id = 'room';
        await db.outboxDao.enqueue(
          outgoingJob(
            id,
            'local',
            'hello',
            thread: 'topic',
            replyId: 'quote',
            replyAuthor: 'alice',
            replyBody: 'hi',
          ),
        );
        await db.outboxDao.enqueue(
          outgoingJob('other', 'elsewhere', 'invisible'),
        );
        final preview = await outgoingPreview(
          db,
          id,
          Stream<MessagePreview?>.value(null),
        ).first;
        expect(preview?.text, 'hello');
        final history = StreamController<List<ChatMessage>>();
        final rows = StreamIterator(
          outgoingTimeline(db, id, history.stream, sender: 'me'),
        );
        addTearDown(history.close);
        addTearDown(rows.cancel);
        history.add([]);
        expect(await rows.moveNext(), isTrue);
        final job = rows.current.single;
        expect(job.queueToken, 'local');
        expect(job.sendStatus, MessageSendStatus.waiting);
        expect(job.threadId, 'topic');
        expect(job.replyTo, 'quote');
        expect(job.timestamp.millisecondsSinceEpoch, greaterThan(0));
        history.add([
          ChatMessage(
            id: matrix ? 'local' : '1',
            eventId: matrix ? r'$remote' : 'local',
            conversationId: id,
            sender: 'me',
            body: 'hello',
            timestamp: job.timestamp,
            security: const MessageSecurity.plaintext(),
            incoming: false,
            sendStatus: MessageSendStatus.send,
          ),
        ]);
        expect(await rows.moveNext(), isTrue);
        expect(rows.current.single.queueToken, isNull);
        await db.outboxDao.remove(id, 'local');
        expect(await rows.moveNext(), isTrue);
        expect(rows.current.single.sendStatus, MessageSendStatus.send);
      },
    );
  }
}
