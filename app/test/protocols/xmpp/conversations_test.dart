// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/conversations.dart';

void main() {
  test(
    'cached avatars belong to the contact or room, not a resource',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final chats = XmppConversations(
        const StoredAccount(
          id: 'x',
          config: XmppConfig('me@example.org', '', null),
        ),
        db,
        XmppService(),
      );
      const room = 'room@conference.example.org';
      const peer = 'bob@example.org';
      await db.cacheDao.storeThumbnail(
        '$room/Bob',
        'a',
        Uint8List.fromList([1]),
      );
      await db.cacheDao.storeThumbnail(peer, 'b', Uint8List.fromList([2]));
      expect(await chats.cachedAvatar('$peer/phone'), [2]);
      expect(await chats.cachedAvatar('$room/Bob'), isNull);
      await db.cacheDao.storeThumbnail(room, 'c', Uint8List.fromList([3]));
      expect(await chats.cachedAvatar('$room/Bob'), [3]);
    },
  );
}
