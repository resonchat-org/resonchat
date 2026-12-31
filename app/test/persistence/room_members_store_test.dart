// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';

void main() {
  test('room member codec keeps the fields the read ring needs', () {
    final occupants = [
      Occupant(
        nick: 'alice',
        affiliation: 'member',
        role: 'participant',
        realJid: 'alice@example.com',
        show: PresenceShow.away,
      ),
      const Occupant(nick: 'bob', affiliation: 'owner', role: 'none'),
    ];
    final decoded = decodeRoomMembers(encodeRoomMembers(occupants));
    expect(decoded, occupants);
  });

  test('saved roster survives reopen and leaves with the chat', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const room = 'room@muc.example';
    await db.roomsDao.saveRoomMembers(
      room,
      encodeRoomMembers(const [
        Occupant(
          nick: 'alice',
          affiliation: 'member',
          role: 'participant',
          realJid: 'alice@example.com',
        ),
      ]),
    );
    await db.metadataDao.setMetaValue('roomXmembers:other', 'unrelated');
    await db.metadataDao.setMetaValue('ROOM_MEMBERS:upper', 'unrelated');
    final blobs = await db.roomsDao.roomMemberBlobs();
    expect(blobs.keys, ['room@muc.example']);
    expect(decodeRoomMembers(blobs[room]!).single.realJid, 'alice@example.com');

    await db.conversationsDao.upsertChat(room, isGroup: true, mucNick: 'me');
    await db.conversationsDao.deleteChat(room);
    expect(await db.roomsDao.roomMemberBlobs(), isEmpty);
  });
}
