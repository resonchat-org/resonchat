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

import 'package:resonchat/persistence/database.dart';

/// Gajim `Trust` — four levels, stored as the enum [name] in SQL.
enum FingerprintTrust {
  /// Gajim UNTRUSTED — do not encrypt to this identity.
  untrusted,

  /// Gajim UNDECIDED — not yet decided; do not encrypt.
  undecided,

  /// Gajim BLIND — blindly trusted until verified.
  blind,

  /// Gajim VERIFIED — compared out-of-band.
  verified;

  /// Wire form in [OmemoIdentities.trust] / `enc_mode` trust suffix.
  String get wire => name;

  /// Whether outbound encryption may include this identity (Gajim
  /// `is_trusted`: VERIFIED or BLIND).
  bool get allowsEncrypt =>
      this == FingerprintTrust.blind || this == FingerprintTrust.verified;

  /// Parses a stored label.
  static FingerprintTrust parse(String? raw) => switch (raw) {
    'untrusted' => FingerprintTrust.untrusted,
    'undecided' => FingerprintTrust.undecided,
    'verified' => FingerprintTrust.verified,
    'blind' => FingerprintTrust.blind,
    _ => FingerprintTrust.undecided,
  };

  /// Lower trust wins when a message encrypts to several devices.
  static FingerprintTrust minOf(Iterable<FingerprintTrust> values) {
    var best = FingerprintTrust.verified;
    var any = false;
    for (final t in values) {
      any = true;
      if (t.index < best.index) best = t;
    }
    return any ? best : FingerprintTrust.undecided;
  }
}

/// How [FingerprintTrustStore] picks trust for a newly seen identity.
typedef BlindTrustPolicy = Future<bool> Function();

/// Persists fingerprints, trust, and active/inactive in [OmemoIdentities].
class FingerprintTrustStore {
  FingerprintTrustStore(this._db, {BlindTrustPolicy? blindTrustEnabled})
    : _blindTrustEnabled = blindTrustEnabled ?? (() async => true);

  final AppDatabase _db;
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

  /// Gajim `get_default_trust` for a newly seen identity under [jid].
  Future<FingerprintTrust> defaultTrustFor(String jid) async {
    if (!await _blindTrustEnabled()) return FingerprintTrust.undecided;
    final bare = jid.toLowerCase();
    final cautious =
        await (_db.select(_db.omemoIdentities)..where(
              (t) =>
                  t.bareJid.equals(bare) &
                  (t.trust.equals('untrusted') | t.trust.equals('undecided')),
            ))
            .get();
    if (cautious.isEmpty) return FingerprintTrust.blind;
    return FingerprintTrust.undecided;
  }

  /// Missing row → default as if newly seen (blind or undecided by policy).
  Future<FingerprintTrust> getTrust(String jid, String fingerprint) async {
    final row = await identity(jid, fingerprint);
    if (row == null) return defaultTrustFor(jid);
    return FingerprintTrust.parse(row.trust);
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
      (await getTrust(jid, fingerprint)).allowsEncrypt;

  /// Gajim-style: skip untrusted / undecided **or** inactive devices.
  Future<bool> mayEncryptToActive(String jid, String fingerprint) async {
    final row = await identity(jid, fingerprint);
    if (row == null) {
      // No row yet: encrypt only when the default would be blind.
      return (await defaultTrustFor(jid)).allowsEncrypt;
    }
    if (!FingerprintTrust.parse(row.trust).allowsEncrypt) return false;
    return row.active;
  }

  /// Lowest trust among active identities on [omemo2] for [jid], for message
  /// labels. Null when none are active.
  Future<FingerprintTrust?> aggregateActiveTrust(
    String jid, {
    required bool omemo2,
  }) async {
    final rows = await identitiesFor(jid, omemo2: omemo2);
    final active = [
      for (final r in rows)
        if (r.active && r.deviceId != 0) FingerprintTrust.parse(r.trust),
    ];
    if (active.isEmpty) return null;
    return FingerprintTrust.minOf(active);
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
    final trust = existing != null
        ? FingerprintTrust.parse(existing.trust)
        : await defaultTrustFor(bare);
    final lastAct = existing == null || !existing.active
        ? now
        : existing.lastActivation;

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

/// Paint rows from local storage, then replace them after a network refresh.
///
/// Gajim's trust UI reads SQLite (`get_fingerprints`) and lets PEP updates
/// arrive separately. [loadLocal] must not hit the network; [refresh] may.
Future<void> loadFingerprintsLocalThenRefresh({
  required Future<List<PeerFingerprintRow>> Function() loadLocal,
  required Future<List<PeerFingerprintRow>> Function() refresh,
  required void Function(List<PeerFingerprintRow> rows) onLocal,
  required void Function(List<PeerFingerprintRow> rows) onRefreshed,
  void Function(Object error)? onRefreshError,
  required bool Function() disposed,
}) async {
  var rows = const <PeerFingerprintRow>[];
  try {
    rows = await loadLocal();
  } catch (_) {
    // Empty local list is fine; refresh may still fill it.
  }
  if (disposed()) return;
  onLocal(rows);
  try {
    rows = await refresh();
  } catch (e) {
    if (disposed()) return;
    onRefreshError?.call(e);
    return;
  }
  if (disposed()) return;
  onRefreshed(rows);
}

/// One peer device row for the security / trust UI.
class PeerFingerprintRow {
  const PeerFingerprintRow({
    required this.peerJid,
    required this.deviceId,
    required this.fingerprint,
    required this.omemo2,
    required this.trust,
    this.active = true,
    this.displayFingerprint,
  });

  final String peerJid;
  final int deviceId;

  /// Trust-store key: classical IK hex (legacy or OMEMO2 with leading `05`).
  final String fingerprint;
  final bool omemo2;
  final FingerprintTrust trust;
  final bool active;

  /// What the user sees. For OMEMO2 with a pinned `<pq-ik>`, the hybrid
  /// fingerprint; otherwise [fingerprint] (monocles OmemoActivity).
  final String? displayFingerprint;

  /// Fingerprint shown / copied in the UI.
  String get shownFingerprint => displayFingerprint ?? fingerprint;

  PeerFingerprintRow copyWith({
    FingerprintTrust? trust,
    bool? active,
    String? displayFingerprint,
  }) => PeerFingerprintRow(
    peerJid: peerJid,
    deviceId: deviceId,
    fingerprint: fingerprint,
    omemo2: omemo2,
    trust: trust ?? this.trust,
    active: active ?? this.active,
    displayFingerprint: displayFingerprint ?? this.displayFingerprint,
  );
}
