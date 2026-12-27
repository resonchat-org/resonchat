// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/contact_presence.dart';
import 'package:resonchat/protocols/matrix/session.dart';

import 'session_fixture.dart';

void main() {
  const self = '@alice:example.org', peer = '@bob:example.org';
  late MatrixSession session;
  late mx.Client client;
  late String room;
  setUp(() {
    final db = AppDatabase(NativeDatabase.memory());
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
