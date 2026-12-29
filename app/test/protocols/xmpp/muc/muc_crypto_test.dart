// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_crypto.dart';

/// A fixed clock, so the staleness rule is tested rather than slept through.
final _now = DateTime.utc(2026, 5, 1, 12);

/// An occupant whose real JID the room publishes — the common case.
OccupantDevice dev(String nick, {bool reachable = true}) => OccupantDevice(
  nick: nick,
  realJid: '$nick@example.org',
  bundleReachable: reachable,
);

/// An occupant the room does not identify.
///
/// XEP-0045 permits this and plenty of rooms are configured that way, so it is
/// a state to be handled, not an error to be logged.
OccupantDevice anon(String nick, {bool reachable = true}) =>
    OccupantDevice(nick: nick, realJid: null, bundleReachable: reachable);

/// A snapshot read [age] before [_now].
OccupantSnapshot room(
  List<OccupantDevice> occupants, {
  bool complete = true,
  bool joined = true,
  Duration age = Duration.zero,
}) => OccupantSnapshot(
  occupants: occupants,
  readAt: _now.subtract(age),
  complete: complete,
  joined: joined,
);

TrackResolution send({
  required Track requested,
  required OccupantSnapshot snapshot,
  String? ourNick = 'me',
}) => resolveRoomSend(
  requested: requested,
  snapshot: snapshot,
  ourNick: ourNick,
  now: _now,
);

RoomUnreadable audience(OccupantSnapshot snapshot, {String? ourNick = 'me'}) =>
    unreadableOccupants(snapshot: snapshot, ourNick: ourNick, now: _now);

const alice = Occupant(nick: 'alice', affiliation: 'none', role: 'participant');
const quiet = Occupant(nick: 'quiet', affiliation: 'none', role: 'visitor');
const banned = Occupant(
  nick: 'banned',
  affiliation: 'outcast',
  role: 'participant',
);

PrivateRoomSend priv({
  required OccupantSnapshot snapshot,
  String roomJid = 'room@conference.example.org',
  String ourNick = 'me',
  String targetNick = 'alice',
  Occupant? target = alice,
  Track requested = Track.omemo,
}) => resolvePrivateToOccupant(
  roomJid: roomJid,
  ourNick: ourNick,
  targetNick: targetNick,
  target: target,
  snapshot: snapshot,
  requested: requested,
  now: _now,
);

void main() {
  final members = [dev('me'), dev('alice')];
  final unreadable = dev('bob', reachable: false);
  const missingJid = OccupantDevice(
    nick: 'hidden',
    realJid: null,
    bundleReachable: true,
  );

  test('room sends preserve the requested track and explain each refusal', () {
    const unknown = TrackBlocked.unknownPeers;
    const unreachable = TrackBlocked.unreachableDevices;
    final cases = <(String, OccupantSnapshot, TrackBlocked?)>[
      ('not joined', room(members, joined: false), unknown),
      ('partial', room(members, complete: false), unknown),
      ('partial empty', room([], complete: false), unknown),
      ('expired', room(members, age: OccupantSnapshot.maxAge), unknown),
      (
        'fresh',
        room(
          members,
          age: OccupantSnapshot.maxAge - const Duration(milliseconds: 1),
        ),
        null,
      ),
      ('clock skew', room(members, age: const Duration(minutes: -30)), null),
      ('empty', room([]), unreachable),
      ('self only', room([dev('me')]), unreachable),
      ('missing jid', room([dev('me'), missingJid]), unreachable),
      ('missing bundle', room([dev('me'), unreadable]), unreachable),
      ('partly reachable', room([...members, unreadable]), null),
      ('reachable', room(members), null),
    ];
    for (final (name, snapshot, refusal) in cases) {
      for (final track in Track.values) {
        final result = send(requested: track, snapshot: snapshot);
        final reason = '$name / $track';
        final expected = track == Track.none ? null : refusal;
        expect(result.track, track, reason: reason);
        expect(result.blocked, expected, reason: reason);
        expect(result.canSend, expected == null, reason: reason);
        if (expected != null) {
          expect(
            result.alternative,
            isIn([Track.omemo, Track.pqOmemo]),
            reason: reason,
          );
        }
      }
    }
  });

  test('audience summaries exclude self and identify unreachable peers', () {
    final all = audience(room([anon('me'), dev('alice')]));
    expect(all.occupants, isEmpty);
    expect(all.knowsEveryone, isTrue);
    expect(all.summary, contains('Everyone in the room'));
    final one = audience(room([...members, unreadable]));
    expect(one.nicks, ['bob']);
    expect(one.summary, contains('1 person in this room'));
    final two = audience(room([...members, unreadable, anon('carol')]));
    expect(two.count, 2);
    expect(two.nicks, unorderedEquals(['bob', 'carol']));
    expect(two.summary, contains('2 people in this room cannot read this'));
    expect(two.summary, contains('bob'));
    expect(two.summary, contains('carol'));
  });

  test('incomplete or stale audiences report only a lower bound', () {
    final partial = audience(room(members, complete: false));
    expect(partial.knowsEveryone, isFalse);
    expect(partial.summary, contains('could not read the whole room'));
    expect(audience(room(members, joined: false)).knowsEveryone, isFalse);
    final stale = audience(
      room([...members, unreadable], age: const Duration(hours: 1)),
    );
    expect(stale.knowsEveryone, isFalse);
    expect(stale.nicks, ['bob']);
    expect(stale.summary, contains('At least 1'));
  });

  test(
    'private messages use the occupant address and encrypt for its real JID',
    () {
      for (final track in [Track.omemo, Track.pqOmemo]) {
        final result = priv(snapshot: room(members), requested: track);
        expect(result.canSend, isTrue);
        expect(result.address, 'room@conference.example.org/me/alice');
        expect(result.toJid, 'alice@example.org');
        expect(result.resolution.track, track);
      }
    },
  );

  test('private addressing failures leave no usable recipient', () {
    const slash = Occupant(
      nick: 'a/b',
      affiliation: 'none',
      role: 'participant',
    );
    for (final (target, refusal) in [
      (quiet, PrivateRefusal.notAddressable),
      (banned, PrivateRefusal.notAddressable),
      (slash, PrivateRefusal.malformedAddress),
    ]) {
      final result = priv(
        snapshot: room([dev('me'), dev(target.nick)]),
        targetNick: target.nick,
        target: target,
      );
      expect(result.refusal, refusal, reason: target.nick);
      expect(result.canSend, isFalse);
      expect(result.address, isNull);
      expect(result.toJid, isNull);
    }
    final missing = priv(snapshot: room([dev('me')]), target: null);
    expect(missing.refusal, PrivateRefusal.notPresent);
    expect(missing.address, isNull);
    final malformed = priv(
      snapshot: room(members),
      roomJid: 'room@conference.example.org/me',
    );
    expect(malformed.refusal, PrivateRefusal.malformedAddress);
    expect(malformed.address, isNull);
  });

  test('private delivery needs a current roster and a reachable target', () {
    for (final snapshot in [
      room(members, joined: false),
      room(members, complete: false),
      room(members, age: const Duration(hours: 1)),
    ]) {
      final result = priv(snapshot: snapshot);
      expect(result.refusal, PrivateRefusal.audienceUnknown);
      expect(result.resolution.blocked, TrackBlocked.unknownPeers);
      expect(result.address, isNull);
      expect(result.toJid, isNull);
    }
    for (final target in [anon('alice'), dev('alice', reachable: false)]) {
      final result = priv(snapshot: room([dev('me'), dev('bob'), target]));
      expect(result.canSend, isFalse);
      expect(result.resolution.blocked, TrackBlocked.unreachableDevices);
    }
    expect(
      priv(snapshot: room([dev('me'), dev('bob')])).resolution.blocked,
      TrackBlocked.unknownPeers,
    );
  });
}
