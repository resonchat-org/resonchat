// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';

import 'capabilities_fixture.dart';

void main() {
  const jid = 'peer@example.org';
  final classic = caps(devices: {1, 2});
  final one = caps(devices: {1, 2}, pq: {1});
  final all = caps(devices: {1, 2}, pq: {1, 2});
  final incomplete = caps(devices: {1, 2}, omemo: {1});
  final unknown = caps(devices: {}, classicReliable: false, pqReliable: false);

  test('an empty device list is not full PQ coverage', () {
    expect(everyDeviceIsPq(caps(devices: {})), isFalse);
  });

  test('new PQ support suggests an upgrade for the affected chat', () {
    final advice = compareCapabilities(
      chatJid: jid,
      chosen: Track.standard,
      previous: classic,
      current: one,
    )!;
    expect(advice.chatJid, jid);
    expect(advice.blocked, isNull);
    expect(advice.suggestion, Track.pq);
  });

  test('loss of the chosen track warns without suggesting plaintext', () {
    for (final (track, previous, current) in [
      (Track.standard, classic, incomplete),
      (Track.pq, all, classic),
    ]) {
      final advice = compareCapabilities(
        chatJid: jid,
        chosen: track,
        previous: previous,
        current: current,
      )!;
      expect(advice.blocked, isNotNull, reason: track.name);
      expect(advice.track, track);
      expect(advice.suggestion, Track.standard);
    }
  });

  test('unchanged availability and unreliable lookups produce no advice', () {
    for (final (label, track, previous, current) in [
      ('spare PQ added', Track.standard, one, all),
      ('unused PQ lost', Track.standard, all, classic),
      ('one PQ still available', Track.pq, all, one),
      ('already blocked', Track.standard, incomplete, incomplete),
      ('recovered', Track.standard, unknown, all),
      ('lost lookup', Track.standard, classic, unknown),
      ('both unknown', Track.pq, unknown, unknown),
    ]) {
      expect(
        compareCapabilities(
          chatJid: jid,
          chosen: track,
          previous: previous,
          current: current,
        ),
        isNull,
        reason: label,
      );
    }
  });
}
