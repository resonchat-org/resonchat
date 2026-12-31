// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

class _Client extends Fake implements mx.Client {
  final calls = <Invocation>[];
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if ([#createRoom, #createGroupChat].contains(invocation.memberName)) {
      calls.add(invocation);
      return Future.value(const mx.RoomId('!news:test'));
    }
    return super.noSuchMethod(invocation);
  }

  @override
  Future<List<mx.RoomAlias>> getLocalAliases(mx.RoomId id) async => [
    const mx.RoomAlias('#news:test'),
  ];
  @override
  Future<Map<String, Object?>> getRoomStateWithKey(
    mx.RoomId id,
    String type,
    String key, {
    mx.Format? format,
  }) async => {
    'alias': '#main:test',
    'alt_aliases': ['#news:test', '#other:test'],
    'custom': 42,
  };
  Map<String, Object?>? written;
  @override
  Future<mx.EventId> setRoomStateWithKey(
    mx.RoomId id,
    String type,
    String key,
    Map<String, Object?> body,
  ) async {
    expect(type, mx.EventTypes.RoomCanonicalAlias);
    written = body;
    return const mx.EventId(r'$alias');
  }

  @override
  mx.Room? getRoomById(mx.RoomId id) => mx.Room(id: id, client: this);
}

class _Session extends Fake implements MatrixSession {
  @override
  final _Client client = _Client();
  @override
  final account = const StoredAccount(
    id: 'm',
    config: MatrixConfig('@me:test'),
  );
}

void main() {
  test(
    'selecting an existing alias preserves other aliases and extension fields',
    () async {
      final session = _Session();
      await MatrixRooms(session).setMainAlias(
        session.client.getRoomById(const mx.RoomId('!r:test'))!,
        const mx.RoomAlias('#news:test'),
      );
      expect(session.client.written, {
        'alias': '#news:test',
        'alt_aliases': ['#other:test'],
        'custom': 42,
      });
    },
  );

  test('a blank channel name leaves only the requested alias', () async {
    final session = _Session();
    await MatrixRooms(session).createChannel('  ', '#news:test');
    final args = session.client.calls.single.namedArguments;
    expect(args[#name], isNull);
    expect(args[#roomAliasName], 'news');
  });

  test(
    'public channels are listed, joinable and created without encryption',
    () async {
      final session = _Session();
      final rooms = MatrixRooms(session);
      await expectLater(
        rooms.createChannel('News', '#news:other'),
        throwsFormatException,
      );
      final chat = await rooms.createChannel(' News ', '#news:test');
      expect(chat.conversationId, '!news:test');
      final request = session.client.calls.single;
      expect(request.memberName, #createRoom);
      expect(request.namedArguments[#initialState], isNull);
      expect(
        {...request.namedArguments}..removeWhere((_, value) => value == null),
        {
          #name: 'News',
          #roomAliasName: 'news',
          #visibility: mx.Visibility.public,
          #preset: mx.CreateRoomPreset.publicChat,
        },
      );
      await rooms.createGroup('Friends', ['@a:test']);
      final group = session.client.calls.last;
      expect(group.memberName, #createGroupChat);
      expect(group.namedArguments[#enableEncryption], isTrue);
      expect(group.namedArguments[#invite], ['@a:test']);
    },
  );
}
