// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/protocols/xmpp/muc/room_activity.dart';

void main() {
  final from = JID.fromString('room@test/Alice');
  late RoomState room;
  setUp(() => room = RoomState(roomJid: from.toBare(), joined: true));
  List<RoomActivity> presenceEvents({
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
  RoomActivity? presence({
    String? status,
    String role = 'participant',
    String affiliation = 'member',
  }) => presenceEvents(
    status: status,
    role: role,
    affiliation: affiliation,
  ).singleOrNull;

  test('destroy notifications must address our occupant', () {
    final stanza = Stanza.presence(
      from: from.toString(),
      type: 'unavailable',
      children: [
        XMLNode.xmlns(
          tag: 'x',
          xmlns: mucUserXmlns,
          children: [XMLNode(tag: 'destroy')],
        ),
      ],
    );
    room.nick = 'Bob';
    expect(xmppRoomActivity(stanza, room, from), isEmpty);
    room.nick = 'Alice';
    expect(
      xmppRoomActivity(stanza, room, from).single.kind,
      RoomActivityKind.destroyed,
    );
  });

  test(
    'ignore the initial roster and unchanged presence, retain only nicknames',
    () {
      room.joined = false;
      expect(presence(), isNull);
      room.joined = true;
      final join = presence()!;
      expect(join.kind, RoomActivityKind.online);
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
      expect(presence(status: '')?.kind, RoomActivityKind.offline);
    },
  );

  test('only a direct grant of admin to a nonmember also reports a join', () {
    List<RoomActivity> grant() =>
        presenceEvents(affiliation: 'admin', role: 'moderator');
    expect(grant().single.kind, RoomActivityKind.online);
    room.members['Alice'] = const RoomMember(
      'Alice',
      Affiliation.none,
      Role.participant,
    );
    final events = grant();
    expect(events.map((e) => e.kind), [
      RoomActivityKind.joined,
      RoomActivityKind.admin,
    ]);
    expect(events.first.at, events.last.at);
    expect(events.map((e) => e.name), ['Alice', 'Alice']);
    room.members['Alice'] = const RoomMember(
      'Alice',
      Affiliation.member,
      Role.participant,
    );
    expect(grant().single.kind, RoomActivityKind.admin);
  });

  test('membership changes are distinct from presence and demotion', () {
    void previous(Affiliation affiliation) {
      room.members['Alice'] = RoomMember(
        'Alice',
        affiliation,
        Role.participant,
      );
    }

    previous(Affiliation.none);
    expect(presence()?.kind, RoomActivityKind.joined);
    previous(Affiliation.admin);
    expect(presence()?.kind, RoomActivityKind.member);
    previous(Affiliation.member);
    expect(presence(affiliation: 'none')?.kind, RoomActivityKind.left);
    expect(
      presence(status: '321', role: 'none', affiliation: 'none')?.kind,
      RoomActivityKind.left,
    );
  });

  testWidgets('only presence expires after one hour even in an idle room', (
    tester,
  ) async {
    final log = StreamController<List<RoomActivity>>();
    final now = tester.binding.clock.now;
    RoomActivity event(RoomActivityKind kind, int minutes) =>
        RoomActivity(kind, now().subtract(Duration(minutes: minutes)));
    final joined = event(RoomActivityKind.joined, 120);
    final left = event(RoomActivityKind.left, 90);
    final online = event(RoomActivityKind.online, 59);
    final offline = event(RoomActivityKind.offline, 45);
    final updates = <List<RoomActivity>>[];
    final sub = visibleRoomActivity(log.stream, now: now).listen(updates.add);
    log.add([
      joined,
      left,
      event(RoomActivityKind.offline, 60),
      online,
      offline,
    ]);
    await tester.pump();
    expect(updates.single, [joined, left, online, offline]);
    await tester.pump(const Duration(minutes: 1));
    expect(updates.last, [joined, left, offline]);
    await tester.pump(const Duration(minutes: 14));
    expect(updates.last, [joined, left]);
    log.add([event(RoomActivityKind.online, 0)]);
    await tester.pump();
    unawaited(sub.cancel());
    await tester.pump();
    expect(log.hasListener, isFalse);
    unawaited(log.close());
  });

  test('archived subjects do not create new room events', () async {
    final events = <RoomActivity>[];
    final manager = RoomActivityManager(
      (_) async => room,
      (_, event) async => events.addAll(event),
      (_) => false,
    );
    final stanza = Stanza.message(
      from: from.toString(),
      type: 'groupchat',
      children: [XMLNode(tag: 'subject', text: 'old')],
    );
    final state = StanzaHandlerData(false, false, stanza, TypedMap());
    state.extensions.set(
      MAMData('query', DelayedDeliveryData(from.toBare(), DateTime.utc(2024))),
    );
    await manager.getIncomingStanzaHandlers().last.callback(stanza, state);
    expect(events, isEmpty);
  });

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
        ).singleOrNull;
    room.subject = 'old';
    expect(topic('old'), isNull);
    expect(topic('new', delayed: true), isNull);
    expect(topic('new')?.value, 'new');
    expect(topic('')?.kind, RoomActivityKind.topicCleared);
  });
}
