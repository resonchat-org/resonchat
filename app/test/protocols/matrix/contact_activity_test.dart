// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/contact_presence.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

import 'session_fixture.dart';

void main() {
  const self = '@alice:example.org', peer = '@bob:example.org';
  late MatrixSession session;
  late mx.Client client;
  late String room;
  setUp(() {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    session = createMatrixSession(
      const StoredAccount(id: 'm', config: MatrixConfig(self)),
      db,
      ConversationVisibility(),
    );
    addTearDown(session.dispose);
    client = session.client;
    room = client.rooms.single.id;
  });

  void blockPeer() {
    client.accountData[MatrixBlocks.type] = mx.BasicEvent(
      type: MatrixBlocks.type,
      content: {
        'ignored_users': {peer: {}},
      },
    );
    session.refreshBlocks();
  }

  test(
    'typing sync ignores self and blocked users and clears on block',
    () async {
      var refreshes = 0;
      final rooms = session.roomChanges.listen((_) => refreshes++);
      addTearDown(rooms.cancel);
      final states = <TypingState>[];
      final sub = session.typing.watch(room).listen(states.add);
      addTearDown(sub.cancel);
      Future<void> sync(List<String> users) async {
        client.onSync.add(
          mx.SyncUpdate.fromJson({
            'next_batch': 'next',
            'rooms': {
              'join': {
                room: {
                  'ephemeral': {
                    'events': [
                      {
                        'type': 'm.typing',
                        'content': {'user_ids': users},
                      },
                    ],
                  },
                },
              },
            },
          }),
        );
        await Future<void>.delayed(Duration.zero);
      }

      await sync([self]);
      await sync([self, peer]);
      expect(states, [TypingState.inactive, TypingState.composing]);
      expect(refreshes, 0);
      client.onSync.add(
        mx.SyncUpdate.fromJson({
          'next_batch': 'mixed',
          'rooms': {
            'join': {
              room: {
                'unread_notifications': {'notification_count': 1},
                'ephemeral': {
                  'events': [
                    {
                      'type': 'm.typing',
                      'content': {
                        'user_ids': [peer],
                      },
                    },
                  ],
                },
              },
            },
          },
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(refreshes, 1);
      blockPeer();
      await sync([peer]);
      expect(states, [
        TypingState.inactive,
        TypingState.composing,
        TypingState.inactive,
      ]);
    },
  );

  test(
    'a DM without counts or cached presence shows a dot until the peer leaves',
    () async {
      client.accountData['m.direct'] = mx.BasicEvent(
        type: 'm.direct',
        content: {
          peer: [room],
        },
      );
      final visible = <bool>[];
      final sub = watchMatrixPresence(
        session,
        room,
      ).listen((p) => visible.add(p != null));
      addTearDown(sub.cancel);
      await pumpEventQueue();
      expect(visible.last, isTrue);
      final current = client.rooms.single;
      // ignore: invalid_use_of_internal_member
      current.setState(
        mx.Event(
          room: current,
          type: mx.EventTypes.RoomMember,
          stateKey: peer,
          senderId: const mx.UserId(peer),
          content: {'membership': 'leave'},
          eventId: const mx.EventId(r'$leave'),
          originServerTs: DateTime.utc(2026),
        ),
      );
      session.refresh();
      await pumpEventQueue();
      expect(visible.last, isFalse);
      expect(matrixRoomAudience(current).showMembers, isFalse);
    },
  );

  test(
    'Matrix last activity is visible until the contact is active again',
    () async {
      final seen = <DateTime?>[];
      final sub = watchMatrixMemberPresence(
        session,
        peer,
      ).listen((p) => seen.add(p?.idleSince));
      addTearDown(sub.cancel);
      final event = mx.CachedPresence(
        mx.PresenceType.offline,
        60000,
        null,
        false,
        const mx.UserId(peer),
      );
      client.onPresenceChanged.add(event);
      await pumpEventQueue();
      expect(seen.last, isNotNull);
      expect(seen.last, event.lastActiveTimestamp);
      client.onPresenceChanged.add(
        mx.CachedPresence(
          mx.PresenceType.online,
          1000,
          null,
          true,
          const mx.UserId(peer),
        ),
      );
      await pumpEventQueue();
      expect(seen.last, isNull);
    },
  );

  test(
    'a late direct chat mapping starts presence and blocking clears it',
    () async {
      final summary = client.rooms.single.summary
        ..mJoinedMemberCount = 2
        ..mInvitedMemberCount = 0;
      final statuses = <String?>[];
      final sub = watchMatrixPresence(
        session,
        room,
      ).listen((p) => statuses.add(p?.status));
      addTearDown(sub.cancel);
      await Future<void>.delayed(Duration.zero);
      expect(statuses, [null]);
      client.accountData['m.direct'] = mx.BasicEvent(
        type: 'm.direct',
        content: {
          peer: [room],
        },
      );
      session.refresh();
      await Future<void>.delayed(Duration.zero);
      Future<void> online() async {
        client.onPresenceChanged.add(
          mx.CachedPresence.fromJson({
            'user_id': peer,
            'presence': 'online',
            'status_msg': 'Here',
          }),
        );
        await Future<void>.delayed(Duration.zero);
      }

      await online();
      expect(statuses.last, 'Here');
      summary.mJoinedMemberCount = 1;
      session.refresh();
      await online();
      expect(statuses.last, isNull);
      summary.mJoinedMemberCount = 2;
      session.refresh();
      await online();
      expect(statuses.last, 'Here');
      summary.mInvitedMemberCount = 1;
      session.refresh();
      await online();
      expect(statuses.last, isNull);
      summary.mInvitedMemberCount = 0;
      session.refresh();
      await online();
      expect(statuses.last, 'Here');
      blockPeer();
      await Future<void>.delayed(Duration.zero);
      expect(statuses.last, isNull);
    },
  );
}
