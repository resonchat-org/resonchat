// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/protocols/xmpp/muc/room_activity.dart';

void main() {
  final from = JID.fromString('room@test/Alice');
  late RoomState room;
  setUp(() => room = RoomState(roomJid: from.toBare(), joined: true));
  RoomActivity? presence({
    String? status,
    String role = 'participant',
    String affiliation = 'member',
  }) => xmppRoomActivity(
    Stanza.presence(
      from: from.toString(),
      type: status == null ? null : 'unavailable',
      children: [
        XMLNode.xmlns(
          tag: 'x',
          xmlns: mucUserXmlns,
          children: [
            XMLNode(
              tag: 'item',
              attributes: {
                'role': role,
                'affiliation': affiliation,
                'jid': 'private@test',
                'nick': 'B',
              },
            ),
            if (status != null)
              XMLNode(tag: 'status', attributes: {'code': status}),
          ],
        ),
      ],
    ),
    room,
    from,
  );
  test(
    'ignore the initial roster and unchanged presence, retain only nicknames',
    () {
      room.joined = false;
      expect(presence(), isNull);
      room.joined = true;
      final join = presence()!;
      expect(join.kind, RoomActivityKind.joined);
      expect(join.name, 'Alice');
      room.members['Alice'] = const RoomMember(
        'Alice',
        Affiliation.member,
        Role.participant,
      );
      expect(presence(), isNull);
      expect(presence(role: 'moderator')?.kind, RoomActivityKind.moderator);
      expect(presence(affiliation: 'admin')?.kind, RoomActivityKind.admin);
      expect(presence(status: '303')?.value, 'B');
      expect(presence(status: '301')?.kind, RoomActivityKind.banned);
      expect(presence(status: '307')?.kind, RoomActivityKind.kicked);
      expect(presence(status: '332'), isNull);
      expect(presence(status: '')?.kind, RoomActivityKind.left);
    },
  );

  test('only live changes to the group subject are announced', () {
    RoomActivity? topic(String text, {bool delayed = false}) =>
        xmppRoomActivity(
          Stanza.message(
            from: from.toString(),
            type: 'groupchat',
            children: [
              XMLNode(tag: 'subject', text: text),
              if (delayed) XMLNode.xmlns(tag: 'delay', xmlns: 'urn:xmpp:delay'),
            ],
          ),
          room,
          from,
        );
    room.subject = 'old';
    expect(topic('old'), isNull);
    expect(topic('new', delayed: true), isNull);
    expect(topic('new')?.value, 'new');
    expect(topic('')?.kind, RoomActivityKind.topicCleared);
  });
}
