// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';

import 'session_fixture.dart';

void main() {
  test(
    'cached avatar uses the DM peer only until the room becomes a group',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final session = createMatrixSession(
        const StoredAccount(
          id: 'm',
          config: MatrixConfig('@alice:example.org'),
        ),
        db,
        ConversationVisibility(),
      );
      addTearDown(session.dispose);
      final room = session.client.rooms.single;
      const peer = mx.UserId('@bob:example.org');
      const photo = 'mxc://example.org/bob';
      const group = 'mxc://example.org/group';
      session.client.accountData['m.direct'] = mx.BasicEvent(
        type: 'm.direct',
        content: {
          peer: [room.id],
        },
      );
      applyMatrixState(
        room,
        mx.User(peer, room: room, membership: 'join', avatarUrl: photo),
      );
      Future<Uint8List?> avatar() =>
          session.conversations.cachedAvatar(room.id);
      expect(await avatar(), isNull);
      await db.cacheDao.storeThumbnail(photo, photo, Uint8List.fromList([1]));
      expect(await avatar(), [1]);
      room.summary.mJoinedMemberCount = 3;
      expect(await avatar(), isNull);
      applyMatrixState(
        room,
        mx.Event(
          type: mx.EventTypes.RoomAvatar,
          room: room,
          senderId: peer,
          stateKey: '',
          content: {'url': group},
          eventId: const mx.EventId(r'$avatar'),
          originServerTs: DateTime.utc(2026),
        ),
      );
      await db.cacheDao.storeThumbnail(group, group, Uint8List.fromList([2]));
      expect(await avatar(), [2]);
    },
  );

  test(
    'a direct label alone cannot authorize a private send or call',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final session = createMatrixSession(
        const StoredAccount(
          id: 'm',
          config: MatrixConfig('@alice:example.org'),
        ),
        db,
        ConversationVisibility(),
      );
      addTearDown(session.dispose);
      final room = session.client.rooms.single;
      const peer = '@bob:example.org';
      session.client.accountData['m.direct'] = mx.BasicEvent(
        type: 'm.direct',
        content: {
          peer: [room.id],
        },
      );
      expect(isMatrixDirectPeer(room, peer), isFalse);
      expect(matrixDisplayPeer(room), peer);
      expect(matrixRoomAudience(room).showMembers, isFalse);
      room.summary
        ..mJoinedMemberCount = 2
        ..mInvitedMemberCount = 0;
      expect(isMatrixDirectPeer(room, peer), isTrue);
      expect(isMatrixDirectPeer(room, '@other:example.org'), isFalse);
      room.summary.mInvitedMemberCount = 1;
      expect(isMatrixDirectPeer(room, peer), isFalse);
      expect(matrixDisplayPeer(room), isNull);
      expect(matrixRoomAudience(room).showMembers, isTrue);
      room.summary.mInvitedMemberCount = 0;
      // Inject the membership update before the next summary, as in a sync.
      applyMatrixState(
        room,
        mx.Event(
          room: room,
          type: mx.EventTypes.RoomMember,
          stateKey: '@other:example.org',
          senderId: const mx.UserId('@other:example.org'),
          content: {'membership': 'join'},
          eventId: const mx.EventId(r'$join'),
          originServerTs: DateTime.utc(2026),
        ),
      );
      expect(isMatrixDirectPeer(room, peer), isFalse);
      expect(matrixDisplayPeer(room), isNull);
      expect(matrixRoomAudience(room).showMembers, isTrue);
    },
  );

  test(
    'Matrix search matches the displayed edit at the original anchor',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final session = createMatrixSession(
        const StoredAccount(
          id: 'm',
          config: MatrixConfig('@alice:example.org'),
        ),
        db,
        ConversationVisibility(),
      );
      addTearDown(session.dispose);
      final client = session.client;
      final room = client.rooms.single;
      Future<void> save(
        String id,
        String body,
        int minute, {
        bool foreign = false,
      }) async {
        final event = mx.Event(
          content: {
            'msgtype': 'm.text',
            'body': body,
            if (minute > 0) ...{
              'm.relates_to': {
                'rel_type': 'm.replace',
                'event_id': r'$original',
              },
              'm.new_content': {'msgtype': 'm.text', 'body': body},
            },
          },
          type: mx.EventTypes.Message,
          eventId: mx.EventId(id),
          senderId: mx.UserId(foreign ? '@mallory:test' : '@alice:test'),
          originServerTs: DateTime.utc(2026, 1, 1, 0, minute),
          room: room,
        );
        await client.database.storeEventUpdate(
          room.id,
          event,
          mx.EventUpdateType.timeline,
          client,
        );
      }

      await save(r'$original', 'old', 0);
      await save(r'$first', 'earlier', 1);
      await save(r'$second', 'Current', 2);
      await save(r'$foreign', 'forged', 3, foreign: true);
      final matches = await session.conversations.search('current').first;
      expect(matches.single.anchor, r'$original');
      expect(matches.single.body, 'Current');
      expect(await session.conversations.search('old').first, isEmpty);
      expect(await session.conversations.search('forged').first, isEmpty);
    },
  );
}
