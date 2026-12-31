// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/ui_features/room/xmpp/member_actions.dart';

void main() {
  test('a member menu remains bound to the occupant who opened it', () {
    const room = 'room@example.org';
    const selected = (room: room, nick: 'Alice', identity: 'id:original');
    const direct = (room: room, nick: 'Alice', identity: 'jid:a@example.org');
    Occupant member({String? id, String? jid, String role = 'participant'}) =>
        Occupant(
          nick: 'Alice',
          affiliation: 'member',
          role: role,
          occupantId: id,
          realJid: jid,
        );
    expect(matchesOccupant(selected, member(id: 'original')), isTrue);
    expect(matchesOccupant(selected, member(id: 'replacement')), isFalse);
    expect(
      matchesOccupant(selected, member(id: 'original', role: 'none')),
      isFalse,
    );
    expect(matchesOccupant(direct, member(jid: 'a@example.org')), isTrue);
    expect(matchesOccupant(direct, member(jid: 'b@example.org')), isFalse);
    expect(matchesOccupant(direct, member()), isFalse);
  });
}
