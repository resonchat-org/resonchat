// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/avatar/contact_avatar.dart';
import 'package:resonchat/ui/avatar/matrix/avatar_provider.dart';
import 'package:resonchat/ui/avatar/xmpp/avatar.dart';
import 'package:resonchat/ui/avatar/xmpp/avatar_provider.dart';

class _Xmpp extends Fake implements XmppSession {}

class _Matrix extends Fake implements MatrixSession {}

void main() {
  testWidgets(
    'avatar requests retain the owning account and protocol address',
    (tester) async {
      const room = 'group@example.org';
      const matrix = ChatRef(
        accountId: 'm',
        conversationId: '!room:example.org',
      );
      final occupants = <XmppAvatarKey>{};
      final rooms = <ChatRef>{};
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountSessionProvider.overrideWith(
              (ref, id) => id == 'm' ? _Matrix() : _Xmpp(),
            ),
            xmppAvatarProvider.overrideWith((ref, key) async {
              occupants.add(key);
              return null;
            }),
            matrixRoomAvatarProvider.overrideWith((ref, key) {
              rooms.add(key);
              return Stream.value(null);
            }),
          ],
          child: MaterialApp(
            home: Row(
              children: [
                for (final id in ['a', 'b'])
                  XmppOccupantAvatar(
                    chatKey: ChatRef(accountId: id, conversationId: room).key,
                    nick: 'Pat',
                  ),
                ContactAvatar(
                  chatKey: matrix.key,
                  jid: '@pat:example.org',
                  title: 'Pat',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(occupants, {
        (accountId: 'a', jid: '$room/Pat'),
        (accountId: 'b', jid: '$room/Pat'),
      });
      expect(rooms, {matrix});
      expect(find.text('P'), findsNWidgets(3));
    },
  );
  test('initials use the first letter across scripts before falling back to the JID', () {
    for (final (name, expected) in [
      ('Alex Chen', 'A'),
      ('404 Not Found', 'N'),
      ('张三', '张'),
      ('こんにちは', 'こ'),
      ('Привет', 'П'),
      ('العربية', 'ا'),
      ('', 'B'),
    ]) {
      expect(avatarInitial(name, 'bob@x.example'), expected, reason: name);
    }
    expect(avatarInitial('', ''), '?');
  });

  test('avatar tints are opaque and depend on the address', () {
    final bob = tintFor('bob@x.example', Colors.blue);
    expect(bob, tintFor('bob@x.example', Colors.red));
    expect(bob, isNot(tintFor('carol@x.example', Colors.blue)));
    expect(bob.a, 1);
  });
}
