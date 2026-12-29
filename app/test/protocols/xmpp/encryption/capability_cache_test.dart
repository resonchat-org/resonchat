// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// CapabilityService caching. The important property is that a resolved
// answer is reused until something invalidates it, and that a *failed*
// resolution is not cached — otherwise a transient network error would
// pin the chat to "unencrypted" for the whole TTL.

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';

/// Thrown by the fake omemoPubSub() so we can count resolution attempts.
class _Boom implements Exception {
  const _Boom();
}

/// A [OmemoPubSub] whose two lookups this file controls.
///
/// `implements` plus `noSuchMethod` rather than a real manager: only these two
/// methods are reached, and satisfying the superclass constructor would mean
/// building an [OmemoManager], which needs a live connection for no benefit.
class _FakeOmemoPubSub implements OmemoPubSub {
  _FakeOmemoPubSub({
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
  Future<ClassicDeviceList> resolveOmemoDevices(JID jid) async {
    onResolve?.call();
    return ClassicDeviceList(devices, listReadable: readable);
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

class _RoomService extends XmppService {
  _RoomService({AppDatabase? db, FingerprintTrustStore? trust})
    : super(accountDb: db, fingerprintTrust: trust);

  @override
  bool get pqOmemoReady => true;

  int rosterReads = 0;
  @override
  Future<List<Occupant>> roomCryptoMembers(String roomJid) async {
    rosterReads++;
    return [
      for (var i = 0; i < 7; i++)
        Occupant(
          nick: 'user$i',
          affiliation: 'member',
          role: i == 6 ? 'none' : 'participant',
          realJid: 'user$i@example.org',
        ),
    ];
  }
}

void main() {
  late int resolves;

  setUp(() => resolves = 0);

  test('PQ sending does not repeat capability preflight', () async {
    var lists = 0;
    final omemoPubSub = _FakeOmemoPubSub(
      devices: const {},
      readable: false,
      onResolve: () => resolves++,
      pqFetch: (_) async {
        lists++;
        return (devices: <int>{}, listReadable: true);
      },
    );
    final service = CapabilityService(
      omemoPubSub: () => omemoPubSub,
      ourDeviceId: () async => 42,
    );
    final xmpp = XmppService()..attachCapabilities(service);
    final peer = JID.fromString('bob@example.org');
    expect(
      (await xmpp.resolveDirectTrack(peer, Track.pqOmemo)).blocked,
      TrackBlocked.pqOmemoUnavailable,
    );
    expect(
      (await xmpp.sendOnTrack(peer, 'hello', track: Track.pqOmemo)).blocked,
      TrackBlocked.pqOmemoUnavailable,
    );
    expect(lists, 1);
    expect(resolves, 0);
  });

  test('a direct PQ send leaves discovery to the encryptor', () async {
    var lists = 0;
    final omemoPubSub = _FakeOmemoPubSub(
      devices: const {},
      readable: false,
      pqFetch: (_) async {
        lists++;
        return (devices: <int>{}, listReadable: false);
      },
    );
    final service = CapabilityService(
      omemoPubSub: () => omemoPubSub,
      ourDeviceId: () async => 42,
    );
    final xmpp = XmppService()..attachCapabilities(service);

    final result = await xmpp.sendOnTrack(
      JID.fromString('bob@example.org'),
      'hello',
      track: Track.pqOmemo,
    );

    expect(result.sent, isFalse);
    expect(result.blocked, TrackBlocked.pqOmemoUnavailable);
    expect(lists, 0);
    expect(resolves, 0);
  });

  test('room PQ checks run concurrently within the IQ limit, including offline members', () async {
    var active = 0;
    var peak = 0;
    final queried = <String>[];
    final omemoPubSub = _FakeOmemoPubSub(
      devices: const {},
      readable: false,
      onResolve: () => resolves++,
      pqFetch: (jid) async {
        queried.add(jid.toString());
        active++;
        if (active > peak) peak = active;
        await Future<void>.value();
        active--;
        return (devices: {7}, listReadable: true);
      },
    );
    final service = CapabilityService(
      omemoPubSub: () => omemoPubSub,
      ourDeviceId: () async => null,
    );
    final xmpp = _RoomService()..attachCapabilities(service);
    final result = await xmpp.resolveGroupchatTrack(
      roomJid: 'room@conference.example.org',
      requested: Track.pqOmemo,
    );
    expect(result.canSend, isTrue);
    expect(peak, kBundleFetchConcurrency);
    expect(queried, [for (var i = 0; i < 7; i++) 'user$i@example.org']);
    expect(resolves, 0);
  });

  for (final failure in ['empty', 'unreadable', 'exception']) {
    test('one $failure list is left to the room PQ encryptor', () async {
      var queried = 0;
      final omemoPubSub = _FakeOmemoPubSub(
        devices: const {1},
        readable: true,
        pqFetch: (jid) async {
          queried++;
          if (jid.toString() == 'user6@example.org') {
            if (failure == 'exception') throw const _Boom();
            return (devices: <int>{}, listReadable: failure == 'empty');
          }
          return (devices: {7}, listReadable: true);
        },
      );
      final service = CapabilityService(
        omemoPubSub: () => omemoPubSub,
        ourDeviceId: () async => null,
      );
      final xmpp = _RoomService()..attachCapabilities(service);
      final result = await xmpp.sendGroupchatOnTrack(
        JID.fromString('room@conference.example.org'),
        'hello',
        track: Track.pqOmemo,
      );
      expect(result.stanzaId, isNull);
      expect(result.track, Track.pqOmemo);
      expect(result.blocked, TrackBlocked.pqOmemoUnavailable);
      expect(queried, 0);
      expect(xmpp.rosterReads, 1);
    });
  }

  CapabilityService build({Duration ttl = const Duration(minutes: 5)}) =>
      CapabilityService(
        omemoPubSub: () {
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
      omemoPubSub: () => _FakeOmemoPubSub(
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
      omemoPubSub: () => _FakeOmemoPubSub(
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

  for (final track in [Track.omemo]) {
    test(
      'retry on ${track.name} refreshes its failed half of a partial snapshot',
      () async {
        var recovered = false;
        final service = CapabilityService(
          omemoPubSub: () => _FakeOmemoPubSub(
            devices: const {},
            readable: recovered || track != Track.omemo,
            pqReadable: recovered || track != Track.pqOmemo,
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
          track == Track.omemo
              ? TrackBlocked.unreachableDevices
              : TrackBlocked.pqOmemoUnavailable,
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
      omemoPubSub: () => _FakeOmemoPubSub(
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
      omemoPubSub: () => _FakeOmemoPubSub(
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

  test(
    'keyless consent excludes members and is cleared when a PQ key returns',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final trust = FingerprintTrustStore(db);
      const room = 'room@conference.example.org';
      const recovered = 'user0@example.org';
      await db.setMetaValue(
        'keyless_excluded:$room',
        '["$recovered", "user1@example.org"]',
      );
      await db.setMetaValue('keyless_accepted:$room', '["$recovered"]');
      await trust.writeOmemo2Identity(
        recovered,
        'recovered-key',
        deviceId: 7,
        trust: FingerprintTrust.undecided,
        active: true,
      );

      final service = _RoomService(db: db, trust: trust);
      await service.resolveGroupchatTrack(
        roomJid: room,
        requested: Track.omemo,
      );
      expect(await db.metaValue('keyless_accepted:$room'), '["$recovered"]');
      await service.resolveGroupchatTrack(
        roomJid: room,
        requested: Track.pqOmemo,
      );
      expect(
        await db.metaValue('keyless_excluded:$room'),
        '["user1@example.org"]',
      );
      expect(await db.metaValue('keyless_accepted:$room'), '[]');
    },
  );

  test(
    'a room with only explicitly skipped members has no PQ recipient',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const room = 'room@conference.example.org';
      await db.setMetaValue(
        'keyless_excluded:$room',
        '["user0@example.org", "user1@example.org", "user2@example.org", '
            '"user3@example.org", "user4@example.org", "user5@example.org", '
            '"user6@example.org"]',
      );
      final service = _RoomService(db: db, trust: FingerprintTrustStore(db));

      final result = await service.sendGroupchatOnTrack(
        JID.fromString(room),
        'hello',
        track: Track.pqOmemo,
      );

      expect(result.sent, isFalse);
      expect(result.blocked, TrackBlocked.unknownPeers);
    },
  );

  test('a readable snapshot is reused until it expires', () async {
    var resolves = 0;
    final service = CapabilityService(
      omemoPubSub: () => _FakeOmemoPubSub(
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
      omemoPubSub: () => _FakeOmemoPubSub(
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
      omemoPubSub: () => _FakeOmemoPubSub(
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
      omemoPubSub: () => _FakeOmemoPubSub(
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
        omemoPubSub: () => _FakeOmemoPubSub(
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
