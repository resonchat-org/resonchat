// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/protocols/matrix/room_activity.dart';

void main() {
  late mx.Room room;
  setUp(() {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final client = mx.Client(
      'events',
      database: mx.MatrixSdkDatabase('events', DriftMatrixStore(db)),
    );
    addTearDown(client.dispose);
    room = mx.Room(id: const mx.RoomId('!room:test'), client: client);
  });

  List<RoomActivity> events(
    String type,
    Map<String, dynamic> data, {
    Map<String, dynamic>? previous,
    String sender = '@a:test',
    String key = '',
    Set<String> blocked = const {},
  }) => matrixRoomActivity(
    mx.Event(
      type: type,
      eventId: const mx.EventId(r'$e'),
      originServerTs: DateTime.utc(2026),
      room: room,
      stateKey: key,
      senderId: mx.UserId(sender),
      content: data,
      unsigned: {'prev_content': ?previous},
    ),
    blocked: blocked.contains,
  ).toList();

  test(
    'restricted admission changes even when the rule name stays the same',
    () {
      Map<String, dynamic> rule(List<String> ids) => {
        'join_rule': 'restricted',
        'allow': [
          for (final id in ids) {'type': 'm.room_membership', 'room_id': id},
        ],
      };
      final old = rule(['!a:test', '!b:test']);
      expect(
        events(
          'm.room.join_rules',
          rule(['!b:test', '!a:test']),
          previous: old,
        ),
        isEmpty,
      );
      expect(
        events(
          'm.room.join_rules',
          rule(['!b:test']),
          previous: old,
        ).single.kind,
        RoomActivityKind.joinRules,
      );
    },
  );

  test('membership changes distinguish departures and moderation', () {
    RoomActivityKind change(String before, String after, {bool self = true}) =>
        events(
          'm.room.member',
          {'membership': after},
          previous: {'membership': before},
          sender: self ? '@a:test' : '@b:test',
          key: '@a:test',
        ).single.kind;
    expect(change('invite', 'join'), RoomActivityKind.joined);
    expect(change('join', 'leave'), RoomActivityKind.left);
    expect(change('join', 'leave', self: false), RoomActivityKind.kicked);
    expect(change('ban', 'leave', self: false), RoomActivityKind.unbanned);
    expect(change('invite', 'leave'), RoomActivityKind.inviteDeclined);
    expect(
      change('invite', 'leave', self: false),
      RoomActivityKind.inviteRevoked,
    );
    expect(
      change('knock', 'leave', self: false),
      RoomActivityKind.requestDenied,
    );
  });

  test('ignore cosmetic changes, repeated values and blocked users', () {
    const member = {'membership': 'join', 'displayname': 'Ann'};
    expect(
      events(
        'm.room.member',
        {...member, 'avatar_url': 'new'},
        previous: member,
        key: '@a:test',
      ),
      isEmpty,
    );
    expect(events('m.room.avatar', {'url': 'new'}), isEmpty);
    expect(
      events('m.room.pinned_events', {
        'pinned': ['e'],
      }),
      isEmpty,
    );
    expect(
      events('m.room.member', member, key: '@b:test', blocked: {'@b:test'}),
      isEmpty,
    );
    expect(
      events('m.room.topic', {'topic': 'text'}, previous: {'topic': 'text'}),
      isEmpty,
    );
    expect(
      events('m.room.topic', {}, previous: {'topic': 'text'}).single.kind,
      RoomActivityKind.topicCleared,
    );
  });

  test('name each changed role without repeating unchanged room settings', () {
    const levels = {
      'users': {'@a:test': 50, '@b:test': 100},
      'events': {'b': 2, 'a': 1},
    };
    expect(events('m.room.power_levels', levels), isEmpty);
    final changes = events('m.room.power_levels', {
      'users': {'@c:test': 75, '@a:test': 100},
      'events': {'a': 1, 'b': 2},
    }, previous: levels);
    expect(
      {for (final e in changes) e.name: e.kind},
      {
        '@a:test': RoomActivityKind.admin,
        '@b:test': RoomActivityKind.member,
        '@c:test': RoomActivityKind.powerLevel,
      },
    );
  });
}
