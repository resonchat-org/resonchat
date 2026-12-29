// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';
import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/room_membership.dart';

void main() {
  const room = 'room@conference.example.org';
  const target = Occupant(
    nick: 'Lee',
    role: 'participant',
    affiliation: 'member',
    realJid: 'lee@example.org',
  );
  late RoomMembership membership;
  late RoomState state;
  late List<XMLNode> items;
  setUp(() {
    state = RoomState(roomJid: JID.fromString(room), joined: true)
      ..role = Role.moderator
      ..affiliation = Affiliation.member;
    items = [];
    membership = RoomMembership(
      stateFor: (_) async => state,
      epoch: () => 1,
      request: (details) async {
        items.add(
          details.stanza
              .firstTag('query', xmlns: mucAdminXmlns)!
              .firstTag('item')!,
        );
        return Stanza.iq(type: 'result');
      },
    );
  });

  test('a moderator can revoke voice without changing membership', () async {
    expect(
      await membership.setOccupantVoice(room, target, grant: false),
      isTrue,
    );
    expect(
      await membership.setOccupantAffiliation(room, target, 'none'),
      isFalse,
    );
    expect(items.single.attributes, {'nick': 'Lee', 'role': 'visitor'});
  });

  test(
    'an admin without moderator role can revoke membership but not voice',
    () async {
      state
        ..role = Role.participant
        ..affiliation = Affiliation.admin;
      expect(
        await membership.setOccupantVoice(room, target, grant: false),
        isFalse,
      );
      expect(
        await membership.setOccupantAffiliation(room, target, 'none'),
        isTrue,
      );
      expect(items.first.attributes, {
        'jid': target.realJid,
        'affiliation': 'none',
      });
    },
  );

  test('leaving and disconnecting invalidate room privileges', () async {
    final policy = RoomInformation(
      jid: state.roomJid,
      name: 'Team',
      features: const [
        'muc_membersonly',
        'muc_nonanonymous',
        messageModerateXmlns,
      ],
    );
    for (final clear in [() => membership.leave(room), membership.disconnect]) {
      membership.updatePolicy(room, policy);
      expect(await membership.canModerate(room), isTrue);
      expect(membership.isPrivateNonAnonymous(room), isTrue);
      clear();
      expect(await membership.canModerate(room), isFalse);
      expect(membership.isPrivateNonAnonymous(room), isFalse);
      expect(membership.isMembersOnly(room), isFalse);
    }
  });
}
