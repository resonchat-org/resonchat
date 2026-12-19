// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// CapabilityService caching. The important property is that a resolved
// answer is reused until something invalidates it, and that a *failed*
// resolution is not cached — otherwise a transient network error would
// pin the chat to "unencrypted" for the whole TTL.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/dual_track_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';

/// Thrown by the fake tracks() so we can count resolution attempts.
class _Boom implements Exception {
  const _Boom();
}

/// A [DualTrackManager] whose two lookups this file controls.
///
/// `implements` plus `noSuchMethod` rather than a real manager: only these two
/// methods are reached, and satisfying the superclass constructor would mean
/// building an [OmemoManager], which needs a live connection for no benefit.
class _FakeTracks implements DualTrackManager {
  _FakeTracks({
    required this.devices,
    required this.readable,
    this.pqDevices = const <int>{},
    this.pqReadable = true,
    this.onResolve,
    this.pqFetch,
  });

  final Set<int> devices;
  final bool readable;
  final Set<int> pqDevices;
  final bool pqReadable;

  /// Counted on classic resolve only (one resolution = one classic lookup).
  final void Function()? onResolve;

  /// Optional override for the PQ list lookup, used by the race tests.
  final Future<({Set<int> devices, bool listReadable})> Function(JID)? pqFetch;

  @override
  Future<({Set<int> devices, bool listReadable})> resolveOmemoDevices(
    JID jid,
  ) async {
    onResolve?.call();
    return (devices: devices, listReadable: readable);
  }

  @override
  Future<({Set<int> devices, bool listReadable})> fetchPqDeviceIds(
    JID jid,
  ) async {
    final override = pqFetch;
    if (override != null) return override(jid);
    return (devices: pqDevices, listReadable: pqReadable);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not used here');
}

void main() {
  late int resolves;

  setUp(() => resolves = 0);

  CapabilityService build({Duration ttl = const Duration(minutes: 5)}) =>
      CapabilityService(
        tracks: () {
          resolves++;
          throw const _Boom();
        },
        ourDeviceId: () async => 100,
        ttl: ttl,
      );

  test('a failed resolution is not cached', () async {
    final service = build();
    final jid = JID.fromString('bob@example.org');

    await expectLater(service.forChat(jid), throwsA(isA<_Boom>()));
    expect(resolves, 1);

    // A second attempt must retry rather than serve a poisoned entry.
    await expectLater(service.forChat(jid), throwsA(isA<_Boom>()));
    expect(resolves, 2, reason: 'failures must not be cached');
  });

  test('a zero TTL disables reuse of a successful lookup', () async {
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {7},
        readable: true,
        onResolve: () => resolves++,
      ),
      ourDeviceId: () async => 100,
      ttl: Duration.zero,
    );
    final jid = JID.fromString('bob@example.org');
    await service.forChat(jid);
    await service.forChat(jid);
    expect(resolves, 2);
  });

  test('concurrent full and bare JIDs share one lookup', () async {
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {7},
        readable: true,
        onResolve: () => resolves++,
      ),
      ourDeviceId: () async => 100,
    );
    final results = await Future.wait([
      for (final suffix in ['', '/phone', '/web'])
        service.forChat(JID.fromString('bob@example.org$suffix')),
    ]);
    expect(resolves, 1);
    expect(results.every((caps) => identical(caps, results.first)), isTrue);
  });

  for (final track in [Track.standard, Track.pq]) {
    test(
      'retry on ${track.name} refreshes its failed half of a partial snapshot',
      () async {
        var recovered = false;
        final service = CapabilityService(
          tracks: () => _FakeTracks(
            devices: const {},
            readable: recovered || track != Track.standard,
            pqReadable: recovered || track != Track.pq,
          ),
          ourDeviceId: () async => 100,
        );
        final xmpp = XmppService()..attachCapabilities(service);
        final jid = JID.fromString('bob@example.org');
        final first = await xmpp.sendOnTrack(jid, 'hello', track: track);
        expect(first.blocked, TrackBlocked.unknownPeers);
        recovered = true;
        final retry = await xmpp.sendOnTrack(jid, 'hello', track: track);
        expect(
          retry.blocked,
          track == Track.standard
              ? TrackBlocked.unreachableDevices
              : TrackBlocked.pqUnavailable,
        );
      },
    );
  }

  test('an unreadable snapshot is not reused', () async {
    // A lookup that finishes but could read nothing is the timeout path, and it
    // blocks sending. Caching it is what turns one slow moment into "this app
    // will not send to this person" for the whole TTL.
    var resolves = 0;
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {},
        readable: false,
        pqReadable: false,
        onResolve: () => resolves++,
      ),
      ourDeviceId: () async => 100,
    );
    final jid = JID.fromString('bob@example.org');

    expect((await service.forChat(jid)).reliable, isFalse);
    expect((await service.forChat(jid)).reliable, isFalse);
    expect(resolves, 2, reason: 'unreadable answers must be looked up again');
  });

  test('PQ-only peer is reliable without a classic list', () async {
    var resolves = 0;
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {},
        readable: false,
        pqDevices: const {7},
        pqReadable: true,
        onResolve: () => resolves++,
      ),
      ourDeviceId: () async => 100,
    );
    final jid = JID.fromString('bob@example.org');
    final caps = await service.forChat(jid);
    expect(caps.reliable, isTrue);
    expect(caps.pqDevices, {7});
    expect(caps.peerDevices, isEmpty);
    expect(resolves, 1);
    await service.forChat(jid);
    expect(resolves, 1, reason: 'PQ-only answer must be cacheable');
  });

  test('a readable snapshot is reused until it expires', () async {
    var resolves = 0;
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {1},
        readable: true,
        onResolve: () => resolves++,
      ),
      ourDeviceId: () async => 100,
    );
    final jid = JID.fromString('bob@example.org');

    expect((await service.forChat(jid)).reliable, isTrue);
    expect((await service.forChat(jid)).reliable, isTrue);
    expect(resolves, 1, reason: 'a usable answer is what the cache is for');
  });

  test('invalidate and invalidateAll are safe on an empty cache', () {
    final service = build();
    expect(() => service.invalidate(JID.fromString('a@b')), returnsNormally);
    expect(
      () => service.invalidate(JID.fromString('a@b/phone')),
      returnsNormally,
    );
    expect(service.invalidateAll, returnsNormally);
  });

  test('PQ snapshot lookups are coalesced and reused within the TTL', () async {
    final gate = Completer<({Set<int> devices, bool listReadable})>();
    var calls = 0;
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {},
        readable: false,
        pqFetch: (_) {
          calls++;
          return gate.future;
        },
      ),
      ourDeviceId: () async => 100,
    );
    final jid = JID.fromString('bob@example.org');

    final first = service.pqSnapshotFor(jid);
    final second = service.pqSnapshotFor(jid);
    gate.complete((devices: const {7}, listReadable: true));

    final snapshots = await Future.wait([first, second]);
    expect(snapshots.every((s) => s.reliable), isTrue);
    expect(calls, 1, reason: 'concurrent callers share one PEP read');

    await service.pqSnapshotFor(jid);
    expect(calls, 1, reason: 'a fresh snapshot is reused');
  });

  test('PQ snapshot TTL expiry forces a fresh read', () async {
    var calls = 0;
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {},
        readable: false,
        pqFetch: (_) async {
          calls++;
          return (devices: const {7}, listReadable: true);
        },
      ),
      ourDeviceId: () async => 100,
      ttl: Duration.zero,
    );
    final jid = JID.fromString('bob@example.org');

    await service.pqSnapshotFor(jid);
    await service.pqSnapshotFor(jid);
    expect(calls, 2);
  });

  test('an unreadable PQ snapshot is not cached', () async {
    var calls = 0;
    final service = CapabilityService(
      tracks: () => _FakeTracks(
        devices: const {},
        readable: false,
        pqFetch: (_) async {
          calls++;
          return (devices: const <int>{}, listReadable: false);
        },
      ),
      ourDeviceId: () async => 100,
    );
    final jid = JID.fromString('bob@example.org');

    expect((await service.pqSnapshotFor(jid)).reliable, isFalse);
    expect((await service.pqSnapshotFor(jid)).reliable, isFalse);
    expect(calls, 2);
  });

  test(
    'an invalidated in-flight PQ lookup cannot install its answer',
    () async {
      final gate = Completer<({Set<int> devices, bool listReadable})>();
      var calls = 0;
      final service = CapabilityService(
        tracks: () => _FakeTracks(
          devices: const {},
          readable: false,
          pqFetch: (_) {
            calls++;
            return gate.future;
          },
        ),
        ourDeviceId: () async => 100,
      );
      final jid = JID.fromString('bob@example.org');

      final stale = service.pqSnapshotFor(jid);
      await Future<void>.delayed(Duration.zero);
      service.invalidate(jid);
      gate.complete((devices: const {7}, listReadable: true));

      expect(
        (await stale).reliable,
        isTrue,
        reason: 'the old caller still gets a usable answer',
      );
      expect(calls, 1);

      // The invalidated answer must not have been installed. The next caller
      // starts a new read, even though the old future was reliable.
      await service.pqSnapshotFor(jid);
      expect(calls, 2);
    },
  );
}
