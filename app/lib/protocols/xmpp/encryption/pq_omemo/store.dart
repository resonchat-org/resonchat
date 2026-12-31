// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// omemo_pq persistence for one account: sealed device state and sessions,
// PQ identity pins, and monocles trust over the shared identities table.

import 'dart:typed_data';

import 'package:omemo_pq/omemo_pq.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';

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
  final DevicesDao pins;
  final FingerprintTrustStore trust;

  Omemo2SealedState? _state;
  bool _loaded = false;
  final Lock _lock = Lock();

  Future<Omemo2SealedState?> _current() async {
    if (!_loaded) {
      _state = await sealed.load();
      _loaded = true;
    }
    return _state;
  }

  @override
  Future<T?> load<T extends Object>(
    Omemo2StoreKey<T> key,
  ) => _lock.synchronized(() async {
    final jid = key.jid;
    final value = switch (key.kind) {
      Omemo2RecordKind.device => (await _current())?.device.snapshot(),
      Omemo2RecordKind.session =>
        (await _current())?.sessions[(jid, key.deviceId)]?.asUnmodifiableView(),
      Omemo2RecordKind.sessionIds => [
        for (final (owner, id)
            in (await _current())?.sessions.keys ?? const <(String, int)>[])
          if (owner == jid) id,
      ],
      Omemo2RecordKind.pin => await _loadPin(jid, key.fingerprint),
      Omemo2RecordKind.identity => await _loadIdentity(jid, key.fingerprint),
      Omemo2RecordKind.hasVerified => await trust.requiresReview(jid),
      Omemo2RecordKind.blindTrust => await trust.blindTrustEnabled(),
    };
    return value as T?;
  });

  Future<Omemo2Pin?> _loadPin(String jid, String fp) async {
    final bytes = await pins.pinnedPqIdentity(jid, fp);
    return bytes == null ? null : Omemo2Pin(bytes);
  }

  Future<Omemo2Identity?> _loadIdentity(String jid, String fp) async {
    final row = await trust.identity(jid, fp);
    if (row == null) return null;
    return (
      deviceId: row.deviceId == 0 ? null : row.deviceId,
      status: Omemo2FingerprintStatus(
        await trust.requiresVerification(jid, fp)
            ? Omemo2Trust.untrusted
            : omemo2TrustOf(OmemoTrust.parse(row.trust)),
        active: row.active,
        lastActivation: row.lastActivation == 0
            ? null
            : DateTime.fromMillisecondsSinceEpoch(row.lastActivation),
      ),
    );
  }

  @override
  Future<void> commit(Omemo2Changes changes) async {
    if (changes.isEmpty) return;
    final pending = changes.snapshot();
    await _lock.synchronized(() async {
      final current = await _current();
      final writesMetadata = pending.keys.any(
        (key) =>
            key.kind == Omemo2RecordKind.pin ||
            key.kind == Omemo2RecordKind.identity,
      );
      // Only publish the cache after the account DB transaction succeeds.
      // Session-only batches already produce a single atomic blob write.
      _state = writesMetadata
          ? await pins.transaction(() => _write(current, pending))
          : await _write(current, pending);
    });
  }

  Future<Omemo2SealedState?> _write(
    Omemo2SealedState? current,
    Omemo2Changes pending,
  ) async {
    var device = current?.device;
    Map<(String, int), Uint8List>? sessions = pending.resetsSessions(device)
        ? {}
        : null;
    for (final MapEntry(:key, :value) in pending.entries) {
      switch (key.kind) {
        case Omemo2RecordKind.device:
          device = value as Omemo2DeviceState?;
        case Omemo2RecordKind.session:
          sessions ??= {...?current?.sessions};
          final address = (key.jid, key.deviceId);
          if (value == null) {
            sessions.remove(address);
          } else {
            sessions[address] = value as Uint8List;
          }
        case Omemo2RecordKind.pin:
          await _writePin(key.jid, key.fingerprint, value as Omemo2Pin?);
        case Omemo2RecordKind.identity:
          await _writeIdentity(
            key.jid,
            key.fingerprint,
            value as Omemo2Identity?,
          );
        default:
          throw ArgumentError('Read-only record: ${key.kind}');
      }
    }
    if (pending.clearsDevice) {
      await sealed.clear();
      return null;
    }
    if (sessions == null && device == current?.device) return current;
    if (device == null) {
      if (sessions?.isEmpty ?? true) return null;
      throw StateError('OMEMO2 session stored before the device state');
    }
    final next = Omemo2SealedState(device, sessions ?? current?.sessions);
    await sealed.save(next);
    return next;
  }

  Future<void> _writePin(String jid, String fp, Omemo2Pin? pin) async {
    if (pin == null) return pins.unpin(jid, fp);
    if (pin.replace) return pins.replacePin(jid, fp, pin.bytes);
    pin.check(jid, fp, await pins.pinIfAbsent(jid, fp, pin.bytes));
  }

  Future<void> _writeIdentity(
    String jid,
    String fp,
    Omemo2Identity? identity,
  ) async {
    if (identity == null) return trust.deleteIdentity(jid, fp);
    final status = identity.status;
    await trust.writeOmemo2Identity(
      jid,
      fp,
      deviceId: identity.deviceId,
      trust: fingerprintTrustOf(status.trust),
      active: status.active,
      lastActivation: status.lastActivation,
    );
  }
}
