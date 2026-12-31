// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/protocols/matrix/polls.dart';

void main() {
  test('only poll starts are standalone messages in either format', () {
    for (final prefix in ['org.matrix.msc3381.poll', 'm.poll']) {
      expect(isPollUpdate('$prefix.start'), isFalse);
      expect(isPollUpdate('$prefix.response'), isTrue);
      expect(isPollUpdate('$prefix.end'), isTrue);
    }
  });

  group('room polls', _roomPollTests);
}

void _roomPollTests() {
  late mx.Room room;
  setUp(() {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final client = mx.Client(
      'poll',
      database: mx.MatrixSdkDatabase('poll', DriftMatrixStore(db)),
    );
    addTearDown(client.dispose);
    room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
  });

  test('blank and equivalent labels fail before sending a poll', () async {
    for (final options in [
      ['one', '  '],
      ['one', ' one '],
    ]) {
      await expectLater(
        MatrixPoll.create(room, 'question', options, false),
        throwsArgumentError,
      );
    }
  });

  const prefix = 'org.matrix.msc3381.poll', text = 'org.matrix.msc1767.text';
  mx.Event event(
    int i,
    String sender,
    String kind,
    Map<String, dynamic> data, {
    bool stable = false,
    String target = r'$e0',
  }) => mx.Event(
    type: stable ? 'm.poll.$kind' : '$prefix.$kind',
    eventId: mx.EventId('\$e$i'),
    senderId: mx.UserId('@$sender:test'),
    originServerTs: DateTime.utc(2026, 1, 1, 0, i),
    room: room,
    content: {
      if (stable) ...data else '$prefix.$kind': data,
      if (kind != 'start')
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': target},
    },
  );

  test(
    'stable polls count only responses to this poll at or after its start',
    () {
      final start = event(0, 'alice', 'start', {
        'm.poll': {
          'question': {
            'm.text': [
              {'body': 'Pick two'},
            ],
          },
          'kind': 'm.poll.disclosed',
          'max_selections': 2,
          'answers': [
            for (final id in ['a', 'b', 'c'])
              {
                'id': id,
                'm.text': [
                  {'body': id},
                ],
              },
          ],
        },
      }, stable: true);
      final poll = MatrixPoll.parse(start)!;
      expect(poll.question, 'Pick two');
      expect(poll.limit, 2);
      final result = poll.tally([
        event(1, 'bob', 'response', {
          'm.selections': ['a', 'c'],
        }, stable: true),
        event(
          2,
          'alice',
          'response',
          {
            'm.selections': ['b'],
          },
          stable: true,
          target: r'$different',
        ),
        event(-1, 'eve', 'response', {
          'm.selections': ['b'],
        }, stable: true),
        event(3, 'dan', 'response', {
          'm.selections': ['a', 'b', 'c'],
        }, stable: true),
      ]);
      expect(result.counts, {'a': 1, 'b': 0, 'c': 1});
    },
  );

  test('duplicate answer ids cannot create an ambiguous ballot', () {
    final start = event(0, 'alice', 'start', {
      'question': {text: 'Which?'},
      'answers': [
        for (final label in ['Yes', 'No']) {'id': 'same', text: label},
      ],
    });
    expect(MatrixPoll.parse(start), isNull);
  });

  test('only the latest vote counts before the authorized close', () {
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
