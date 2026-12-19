// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/encryption/negotiation.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';

import 'capabilities_fixture.dart';

void main() {
  test('a direct message keeps the requested track or reports the specific blocker', () {
    const unknown = TrackBlocked.unknownPeers;
    const unreachable = TrackBlocked.unreachableDevices;
    const noPq = TrackBlocked.pqUnavailable;
    const noClassic = TrackBlocked.standardUnavailable;
    final cases = [
      ('missing snapshot', null, unknown, unknown),
      (
        'both lookups failed',
        caps(devices: {1}, classicReliable: false, pqReliable: false),
        unknown,
        unknown,
      ),
      (
        'classic lookup failed',
        caps(devices: {1}, pq: {1}, classicReliable: false),
        unknown,
        null,
      ),
      (
        'PQ lookup failed',
        caps(devices: {1}, pq: {1}, pqReliable: false),
        null,
        unknown,
      ),
      ('no devices', caps(devices: {}), unreachable, noPq),
      (
        'only our other device',
        caps(devices: {7}, peer: {}),
        unreachable,
        noPq,
      ),
      ('classic only', caps(devices: {1, 2}), null, noPq),
      ('PQ only', caps(devices: {}, pq: {42}), unreachable, null),
      (
        'partial coverage',
        caps(devices: {1, 2}, omemo: {1}, pq: {1}),
        noClassic,
        null,
      ),
      ('full coverage', caps(devices: {1, 2}, pq: {1, 2}), null, null),
    ];
    for (final (label, snapshot, classic, pq) in cases) {
      for (final (track, expected) in [
        (Track.standard, classic),
        (Track.pq, pq),
        (Track.none, null),
      ]) {
        final result = resolveTrack(requested: track, capabilities: snapshot);
        final reason = '$label / $track';
        expect(result.track, track, reason: reason);
        expect(result.blocked, expected, reason: reason);
        expect(result.canSend, expected == null, reason: reason);
        expect(
          result.alternative,
          expected == null ? null : Track.standard,
          reason: reason,
        );
      }
    }
  });

  test('a PQ negotiation verdict cannot override a standard selection', () {
    final snapshot = caps(devices: {1, 2}, pq: {1}, mode: EncMode.pqOmemo);
    final result = resolveTrack(
      requested: Track.standard,
      capabilities: snapshot,
    );
    expect(result.track, Track.standard);
    expect(result.canSend, isTrue);
  });
}
