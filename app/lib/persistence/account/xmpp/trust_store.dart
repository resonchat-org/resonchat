// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Per-(jid, fingerprint) trust + active/inactive, aligned with Gajim.
//
// Gajim `Trust` (const.py): UNTRUSTED / UNDECIDED / BLIND / VERIFIED.
// Encrypt only to BLIND and VERIFIED (`is_trusted`). New devices get BLIND
// when the blind-trust preference is on (and the contact has no cautious
// identities yet), otherwise UNDECIDED — same as Gajim `get_default_trust`.
//
// Rows live in [OmemoIdentities].

import 'package:drift/drift.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';

/// How [FingerprintTrustStore] picks trust for a newly seen identity.
typedef BlindTrustPolicy = Future<bool> Function();

/// Persists fingerprints, trust, and active/inactive in [OmemoIdentities].
class FingerprintTrustStore {
  FingerprintTrustStore(this._db, {BlindTrustPolicy? blindTrustEnabled})
    : _blindTrustEnabled = blindTrustEnabled ?? (() async => true);

  final AccountDatabase _db;
  final BlindTrustPolicy _blindTrustEnabled;

  /// Lowercase hex without whitespace — stable identity of a row.
  static String normalize(String fingerprint) =>
      fingerprint.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  Future<OmemoIdentity?> identity(String jid, String fingerprint) {
    final bare = jid.toLowerCase();
    final fp = normalize(fingerprint);
    return (_db.select(_db.omemoIdentities)
          ..where((t) => t.bareJid.equals(bare) & t.fingerprint.equals(fp)))
        .getSingleOrNull();
  }

  // Identity changes survive reconnects and device-list cache invalidation.
  // Keep the old trust record intact. Only explicit fingerprint verification
  // can release the new binding.
  static const _changePrefix = 'omemo_identity_change:';
  String _changeKey(String jid, String fp) =>
      '$_changePrefix${normalize(fp)}:${jid.toLowerCase()}';

  Future<void> requireVerification(String jid, String fp, String previous) =>
      _db.metadataDao.setMetaValue(_changeKey(jid, fp), previous);

  Future<void> verifiedIdentity(String jid, String fp) =>
      _db.metadataDao.deleteMetaValue(_changeKey(jid, fp));

  Future<void> verifyLegacy(String jid, String fp) => _db.transaction(() async {
    if ((await identity(jid, fp))?.omemo2 == true) return;
    await setTrust(jid, fp, FingerprintTrust.verified);
    await verifiedIdentity(jid, fp);
  });

  Future<bool> requiresVerification(String jid, String fp) async =>
      await _db.metadataDao.metaValue(_changeKey(jid, fp)) != null;

  Future<Map<(String, String), String>> identityChanges() async {
    final entries = await _db.metadataDao.metaEntriesWithPrefix(_changePrefix);
    final changes = <(String, String), String>{};
    for (final entry in entries) {
      final suffix = entry.key.substring(_changePrefix.length);
      final split = suffix.indexOf(':');
      if (split > 0) {
        changes[(suffix.substring(split + 1), suffix.substring(0, split))] =
            entry.value;
      }
    }
    return changes;
  }

  /// Writes an OMEMO2 row (monocles `storeIdentityKey` / `setFingerprintTrust`).
  /// [deviceId] null keeps the stored device id (0 for a new row);
  /// [lastActivation] null keeps the stored activation time.
  Future<void> writeOmemo2Identity(
    String jid,
    String fingerprint, {
    int? deviceId,
    required FingerprintTrust trust,
    required bool active,
    DateTime? lastActivation,
  }) => _db.transaction(() async {
    final bare = jid.toLowerCase();
    final fp = normalize(fingerprint);
    final existing = await identity(bare, fp);
    if (deviceId != null && deviceId != 0) {
      if (existing?.trust != FingerprintTrust.verified.wire) {
        final previous = await fingerprintOfDevice(
          bare,
          deviceId,
          omemo2: true,
        );
        if (previous != null && previous != fp) {
          await requireVerification(bare, fp, previous);
          trust = FingerprintTrust.undecided;
        }
      }
      await _detachPreviousKey(bare, deviceId, fp, true);
    }
    await _db
        .into(_db.omemoIdentities)
        .insertOnConflictUpdate(
          OmemoIdentitiesCompanion.insert(
            bareJid: bare,
            fingerprint: fp,
            deviceId: deviceId ?? existing?.deviceId ?? 0,
            omemo2: true,
            trust: trust.wire,
            active: active,
            lastActivation: Value(
              lastActivation?.millisecondsSinceEpoch ??
                  existing?.lastActivation ??
                  0,
            ),
          ),
        );
  });

  /// Any verified key for [jid], on either stack (monocles `hasVerifiedKeys`).
  Future<bool> hasVerifiedKeys(String jid) async {
    final rows =
        await (_db.select(_db.omemoIdentities)..where(
              (t) =>
                  t.bareJid.equals(jid.toLowerCase()) &
                  t.trust.equals(FingerprintTrust.verified.wire),
            ))
            .get();
    return rows.isNotEmpty;
  }

  /// The blind-trust-before-verification preference.
  Future<bool> blindTrustEnabled() => _blindTrustEnabled();

  /// A verified key on either stack ends blind trust. Also preserve any
  /// earlier decision to withhold trust, even for an inactive identity.
  Future<bool> requiresReview(String jid) async {
    final bare = jid.toLowerCase();
    final cautious =
        await (_db.select(_db.omemoIdentities)..where(
              (t) =>
                  t.bareJid.equals(bare) &
                  t.trust.isIn([
                    FingerprintTrust.verified.wire,
                    FingerprintTrust.untrusted.wire,
                  ]),
            ))
            .get();
    return cautious.isNotEmpty;
  }

  Future<FingerprintTrust> defaultTrustFor(String jid) async {
    if (await _blindTrustEnabled() && !await requiresReview(jid)) {
      return FingerprintTrust.blind;
    }
    return FingerprintTrust.undecided;
  }

  /// Missing row → default as if newly seen (blind or undecided by policy).
  Future<FingerprintTrust> getTrust(String jid, String fingerprint) async {
    final row = await identity(jid, fingerprint);
    if (row == null) return defaultTrustFor(jid);
    return OmemoTrust.parse(row.trust);
  }

  /// Delete one stored identity row (monocles remove inactive device).
  Future<void> deleteIdentity(String jid, String fingerprint) async {
    final bare = jid.toLowerCase();
    final fp = normalize(fingerprint);
    await (_db.delete(
      _db.omemoIdentities,
    )..where((t) => t.bareJid.equals(bare) & t.fingerprint.equals(fp))).go();
  }

  Future<void> setTrust(
    String jid,
    String fingerprint,
    FingerprintTrust trust,
  ) async {
    final bare = jid.toLowerCase();
    final fp = normalize(fingerprint);
    final existing = await identity(bare, fp);
    if (existing == null) {
      await _db
          .into(_db.omemoIdentities)
          .insert(
            OmemoIdentitiesCompanion.insert(
              bareJid: bare,
              fingerprint: fp,
              deviceId: 0,
              omemo2: false,
              trust: trust.wire,
              active: false,
              lastActivation: const Value(0),
            ),
          );
      return;
    }
    await (_db.update(_db.omemoIdentities)
          ..where((t) => t.bareJid.equals(bare) & t.fingerprint.equals(fp)))
        .write(OmemoIdentitiesCompanion(trust: Value(trust.wire)));
  }

  /// Trusted for encryption (blind or verified) — not active-gated.
  Future<bool> mayEncryptTo(String jid, String fingerprint) async =>
      (await getTrust(jid, fingerprint)).allowsEncrypt &&
      !await requiresVerification(jid, fingerprint);

  /// Gajim-style: skip untrusted / undecided **or** inactive devices.
  Future<bool> mayEncryptToActive(String jid, String fingerprint) async {
    final row = await identity(jid, fingerprint);
    if (row == null) {
      // No row yet: encrypt only when the default would be blind.
      return (await defaultTrustFor(jid)).allowsEncrypt &&
          !await requiresVerification(jid, fingerprint);
    }
    if (!OmemoTrust.parse(row.trust).allowsEncrypt) return false;
    return row.active && !await requiresVerification(jid, fingerprint);
  }

  /// Snapshot the exact session identity. Receiving history must never
  /// reactivate an old key or replace a current device-list binding.
  Future<FingerprintTrust?> receivedTrust(
    String jid,
    int deviceId,
    String fingerprint, {
    required bool omemo2,
  }) async {
    final fp = normalize(fingerprint);
    if (fp.isEmpty || jid.isEmpty || deviceId <= 0) return null;
    final known = await identity(jid, fp);
    if (known != null) return OmemoTrust.parse(known.trust);
    return _db.transaction(() async {
      final existing = await identity(jid, fp);
      if (existing != null) return OmemoTrust.parse(existing.trust);
      final bound = await fingerprintOfDevice(jid, deviceId, omemo2: omemo2);
      final trust = bound == null
          ? await defaultTrustFor(jid)
          : FingerprintTrust.undecided;
      // Device list reconciliation owns activation and key-change review.
      await _db
          .into(_db.omemoIdentities)
          .insert(
            OmemoIdentitiesCompanion.insert(
              bareJid: jid.toLowerCase(),
              fingerprint: fp,
              deviceId: bound == null ? deviceId : 0,
              omemo2: omemo2,
              trust: trust.wire,
              active: false,
              lastActivation: const Value(0),
            ),
          );
      return trust;
    });
  }

  // An announcement contains device ids only. Keep historical trust bound to
  // its key, but never let an announcement reactivate a superseded key.
  Future<void> _detachPreviousKey(
    String bare,
    int deviceId,
    String fp,
    bool omemo2,
  ) async {
    await (_db.update(_db.omemoIdentities)..where(
          (t) =>
              t.bareJid.equals(bare) &
              t.omemo2.equals(omemo2) &
              t.deviceId.equals(deviceId) &
              t.fingerprint.isNotValue(fp),
        ))
        .write(
          const OmemoIdentitiesCompanion(
            active: Value(false),
            deviceId: Value(0),
          ),
        );
  }

  /// Cache the device fingerprint, seeding trust only for a new identity.
  Future<void> rememberDevice({
    required String jid,
    required int deviceId,
    required String fingerprint,
    required bool omemo2,
  }) => _db.transaction(() async {
    final bare = jid.toLowerCase();
    final fp = normalize(fingerprint);
    if (fp.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = await identity(bare, fp);
    final previous = deviceId == 0
        ? null
        : await fingerprintOfDevice(bare, deviceId, omemo2: omemo2);
    final trust = existing != null
        ? OmemoTrust.parse(existing.trust)
        : previous != null && previous != fp
        ? FingerprintTrust.undecided
        : await defaultTrustFor(bare);
    final lastAct = existing == null || !existing.active
        ? now
        : existing.lastActivation;

    if (existing?.trust != FingerprintTrust.verified.wire &&
        previous != null &&
        previous != fp) {
      await requireVerification(bare, fp, previous);
    }
    if (deviceId != 0) {
      await _detachPreviousKey(bare, deviceId, fp, omemo2);
    }
    await _db
        .into(_db.omemoIdentities)
        .insertOnConflictUpdate(
          OmemoIdentitiesCompanion.insert(
            bareJid: bare,
            fingerprint: fp,
            deviceId: deviceId,
            omemo2: omemo2,
            trust: trust.wire,
            active: true,
            lastActivation: Value(lastAct),
          ),
        );
  });

  Future<String?> fingerprintOfDevice(
    String jid,
    int deviceId, {
    required bool omemo2,
  }) async {
    final bare = jid.toLowerCase();
    if (deviceId == 0) return null;
    final row =
        await (_db.select(_db.omemoIdentities)..where(
              (t) =>
                  t.bareJid.equals(bare) &
                  t.omemo2.equals(omemo2) &
                  t.deviceId.equals(deviceId),
            ))
            .getSingleOrNull();
    return row?.fingerprint;
  }

  Future<List<OmemoIdentity>> identitiesFor(String jid, {bool? omemo2}) async {
    final bare = jid.toLowerCase();
    final query = _db.select(_db.omemoIdentities)
      ..where((t) {
        final j = t.bareJid.equals(bare);
        if (omemo2 == null) return j;
        return j & t.omemo2.equals(omemo2);
      });
    final rows = await query.get();
    rows.sort((a, b) {
      final byActive = (b.active ? 1 : 0).compareTo(a.active ? 1 : 0);
      if (byActive != 0) return byActive;
      final byStack = (a.omemo2 ? 1 : 0).compareTo(b.omemo2 ? 1 : 0);
      if (byStack != 0) return byStack;
      return a.deviceId.compareTo(b.deviceId);
    });
    return rows;
  }

  Future<void> syncAnnouncedDevices({
    required String jid,
    required Iterable<int> announcedIds,
    required bool omemo2,
  }) async {
    final bare = jid.toLowerCase();
    final announced = announcedIds.toSet();
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction(() async {
      for (final active in [false, true]) {
        if (active && announced.isEmpty) continue;
        await (_db.update(_db.omemoIdentities)..where(
              (t) =>
                  t.bareJid.equals(bare) &
                  t.omemo2.equals(omemo2) &
                  t.deviceId.isNotValue(0) &
                  t.active.equals(!active) &
                  (active
                      ? t.deviceId.isIn(announced)
                      : t.deviceId.isNotIn(announced)),
            ))
            .write(
              OmemoIdentitiesCompanion(
                active: Value(active),
                lastActivation: active ? Value(now) : const Value.absent(),
              ),
            );
      }
    });
  }
}
