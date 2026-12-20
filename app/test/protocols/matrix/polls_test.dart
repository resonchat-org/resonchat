// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/polls.dart';
import 'package:resonchat/protocols/matrix/store.dart';

void main() {
  test('only poll starts are standalone messages in either format', () {
    for (final prefix in ['org.matrix.msc3381.poll', 'm.poll']) {
      expect(isPollUpdate('$prefix.start'), isFalse);
      expect(isPollUpdate('$prefix.response'), isTrue);
      expect(isPollUpdate('$prefix.end'), isTrue);
    }
  });
  test('only the latest vote counts before the authorized close', () {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final client = mx.Client(
      'poll',
      database: mx.MatrixSdkDatabase('poll', DriftMatrixStore(db)),
    );
    addTearDown(client.dispose);
    final room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
    const prefix = 'org.matrix.msc3381.poll', text = 'org.matrix.msc1767.text';
    mx.Event event(
      int i,
      String sender,
      String kind,
      Map<String, dynamic> data,
    ) => mx.Event(
      type: '$prefix.$kind',
      eventId: mx.EventId('\$e$i'),
      senderId: mx.UserId('@$sender:test'),
      originServerTs: DateTime.utc(2026, 1, 1, 0, i),
      room: room,
      content: {
        '$prefix.$kind': data,
        if (i > 0)
          'm.relates_to': {'rel_type': 'm.reference', 'event_id': r'$e0'},
      },
    );
    final poll = MatrixPoll.parse(
      event(0, 'creator', 'start', {
        'question': {text: 'Test?'},
        'answers': [
          for (final id in ['a', 'b']) {'id': id, text: id},
        ],
      }),
    )!;
    mx.Event vote(int i, String user, String id) => event(i, user, 'response', {
      'answers': [id],
    });
    final votes = [
      vote(1, 'alice', 'a'),
      vote(2, 'alice', 'b'),
      vote(3, 'bob', 'a'),
      event(4, 'bob', 'end', {}),
      vote(5, 'bob', 'invalid'),
    ];
    expect(poll.tally(votes).closed, isFalse);
    expect(poll.tally(votes).counts, isEmpty);
    final result = poll.tally([
      vote(7, 'alice', 'a'),
      event(6, 'creator', 'end', {}),
      ...votes.reversed,
    ]);
    expect(result.closed, isTrue);
    expect(result.counts, {'a': 0, 'b': 1});
  });
}
