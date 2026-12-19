// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// omemo_pq persistence for one account: sealed device state and sessions,
// PQ identity pins, and monocles trust over the shared identities table.

import 'dart:typed_data';

import 'package:omemo_pq/omemo_pq.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pin_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';

/// monocles `FingerprintStatus.Trust` ↔ the stored Gajim-style label.
/// TRUSTED is blind trust; COMPROMISED is never written by monocles' own
/// receive path and is kept as untrusted.
FingerprintTrust fingerprintTrustOf(Omemo2Trust trust) => switch (trust) {
  Omemo2Trust.compromised ||
  Omemo2Trust.untrusted => FingerprintTrust.untrusted,
  Omemo2Trust.undecided => FingerprintTrust.undecided,
  Omemo2Trust.trusted => FingerprintTrust.blind,
  Omemo2Trust.verified || Omemo2Trust.verifiedX509 => FingerprintTrust.verified,
};

Omemo2Trust omemo2TrustOf(FingerprintTrust trust) => switch (trust) {
  FingerprintTrust.untrusted => Omemo2Trust.untrusted,
  FingerprintTrust.undecided => Omemo2Trust.undecided,
  FingerprintTrust.blind => Omemo2Trust.trusted,
  FingerprintTrust.verified => Omemo2Trust.verified,
};

class AppOmemo2Store implements Omemo2Store {
  AppOmemo2Store({
    required this.sealed,
    required this.pins,
    required this.trust,
  });

  final Omemo2DeviceStore sealed;
  final Omemo2PqPinDatabase pins;
  final FingerprintTrustStore trust;

  Omemo2SealedState? _state;
  bool _loaded = false;
  final Lock _writeLock = Lock();

  Future<Omemo2SealedState?> _current() async {
    if (!_loaded) {
      _state = await sealed.load();
      _loaded = true;
    }
    return _state;
  }

  Future<void> _flush() => _writeLock.synchronized(() async {
    final state = _state;
    if (state != null) await sealed.save(state);
  });

  /// Drops the device and its sessions (regenerate).
  Future<void> clear() async {
    await _writeLock.synchronized(sealed.clear);
    _state = null;
    _loaded = true;
  }

  // ------------------------------------------------------------- device

  @override
  Future<Omemo2DeviceState?> loadDeviceState() async =>
      (await _current())?.device;

  @override
  Future<void> storeDeviceState(Omemo2DeviceState state) async {
    final current = await _current();
    if (current == null || !identical(current.device, state)) {
      _state = Omemo2SealedState(state, current?.sessions);
    }
    await _flush();
  }

  // ----------------------------------------------------------- sessions

  @override
  Future<Uint8List?> loadSession(String jid, int deviceId) async =>
      (await _current())?.sessions[(jid, deviceId)];

  @override
  Future<void> storeSession(
    String jid,
    int deviceId,
    Uint8List record, {
    Omemo2DeviceState? deviceState,
  }) => _writeLock.synchronized(() async {
    final current = await _current();
    if (current == null) {
      throw StateError('OMEMO2 session stored before the device state');
    }
    final updated = Omemo2SealedState(deviceState ?? current.device, {
      ...current.sessions,
      (jid, deviceId): record,
    });
    await sealed.save(updated);
    _state = updated;
  });

  @override
  Future<void> deleteSession(String jid, int deviceId) async {
    final current = await _current();
    if (current?.sessions.remove((jid, deviceId)) != null) await _flush();
  }

  @override
  Future<List<int>> sessionDeviceIds(String jid) async => [
    for (final k
        in (await _current())?.sessions.keys ?? const <(String, int)>[])
      if (k.$1 == jid) k.$2,
  ];

  // --------------------------------------------------------------- pins

  @override
  Future<Uint8List?> pinnedPqIdentity(String name, String ikFingerprint) =>
      pins.pinnedPqIdentity(name, ikFingerprint);

  @override
  Future<Uint8List> pinIfAbsent(
    String name,
    String ikFingerprint,
    Uint8List key,
  ) => pins.pinIfAbsent(name, ikFingerprint, key);

  @override
  Future<void> replacePin(String name, String ikFingerprint, Uint8List key) =>
      pins.replacePin(name, ikFingerprint, key);

  // -------------------------------------------------------------- trust

  @override
  Future<Omemo2FingerprintStatus?> getFingerprintStatus(
    String name,
    String fingerprint,
  ) async {
    final row = await trust.identity(name, fingerprint);
    if (row == null) return null;
    return Omemo2FingerprintStatus(
      omemo2TrustOf(OmemoTrust.parse(row.trust)),
      active: row.active,
      lastActivation: row.lastActivation == 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row.lastActivation),
    );
  }

  @override
  Future<void> setFingerprintStatus(
    String name,
    String fingerprint,
    Omemo2FingerprintStatus status,
  ) => trust.writeOmemo2Identity(
    name,
    fingerprint,
    trust: fingerprintTrustOf(status.trust),
    active: status.active,
    lastActivation: status.lastActivation,
  );

  @override
  Future<void> storeIdentityKey(
    String name,
    int deviceId,
    String fingerprint,
    Omemo2FingerprintStatus status,
  ) => trust.writeOmemo2Identity(
    name,
    fingerprint,
    deviceId: deviceId,
    trust: fingerprintTrustOf(status.trust),
    active: status.active,
    lastActivation: status.lastActivation,
  );

  /// A row without a device id was pre-verified from a scanned URI only.
  @override
  Future<bool> hasIdentityKey(String name, String fingerprint) async {
    final row = await trust.identity(name, fingerprint);
    return row != null && row.deviceId != 0;
  }

  @override
  Future<bool> hasVerifiedKeys(String name) => trust.hasVerifiedKeys(name);

  @override
  Future<bool> blindTrustBeforeVerification() => trust.blindTrustEnabled();
}
