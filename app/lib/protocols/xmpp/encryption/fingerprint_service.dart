// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';

/// Account identity storage survives reconnects. Resolve the current device
/// and network managers at use time, including after key regeneration.
class FingerprintService {
  FingerprintService({
    required this._fingerprintTrust,
    required this._pqOmemo,
    required this._myJid,
    required this._classicDeviceId,
    required this._omemoPubSub,
    required this._capabilitiesFor,
    required this._invalidate,
  });

  final FingerprintTrustStore? _fingerprintTrust;
  final PqOmemoManager? _pqOmemo;
  final String? Function() _myJid;
  final Future<int>? Function() _classicDeviceId;
  final OmemoPubSub? Function() _omemoPubSub;
  final Future<ChatCapabilities?> Function(JID) _capabilitiesFor;
  final void Function(JID) _invalidate;

  /// Cache → PEP bundle → remember. [omemo2] only switches the storage and lookup protocol.
  ///
  /// OMEMO2 goes through PQ OMEMO, which builds the session from the PEP
  /// bundle (monocles `buildSessionFromPEP`) and records the identity and the
  /// PQ pin itself.
  Future<String?> fingerprintFor(
    String bare,
    int deviceId, {
    required bool omemo2,
    ClassicDeviceList? classic,
  }) async {
    if (omemo2) {
      final fp = await _pqOmemo?.peerFingerprint(bare, deviceId);
      return fp == null ? null : FingerprintTrustStore.normalize(fp);
    }

    final trust = _fingerprintTrust;
    final cached = await trust?.fingerprintOfDevice(
      bare,
      deviceId,
      omemo2: false,
    );

    final discovered = classic?.fingerprint(deviceId);
    if (cached != null &&
        cached.isNotEmpty &&
        (discovered == null ||
            FingerprintTrustStore.normalize(discovered) == cached)) {
      return cached;
    }
    final fp =
        discovered ??
        (await _omemoPubSub()?.getOmemoBundle(
          JID.fromString(bare),
          deviceId,
        ))?.fingerprint;
    if (fp == null) return null;

    await trust?.rememberDevice(
      jid: bare,
      deviceId: deviceId,
      fingerprint: fp,
      omemo2: false,
    );
    return FingerprintTrustStore.normalize(fp);
  }

  /// Peer fingerprints for the security UI: optional PEP refresh, then local.
  ///
  /// Pass [refreshFromNetwork]: false to paint cached rows immediately; the
  /// security page refreshes in the background afterwards.
  Future<List<PeerFingerprintRow>> peerRows(
    String bareJid, {
    bool refreshFromNetwork = true,
  }) async {
    final bare = JID.fromString(bareJid).toBare().toString();
    if (refreshFromNetwork) {
      try {
        await _refreshPeerFingerprintsFromNetwork(bare);
      } catch (_) {
        // Offline / timeout — keep whatever is already stored.
      }
    }
    return _peerRowsFromStore(bare);
  }

  Future<void> _refreshPeerFingerprintsFromNetwork(String bare) async {
    final trust = _fingerprintTrust;
    final caps = await _capabilitiesFor(JID.fromString(bare));
    if (caps == null) return;
    if (caps.classicReliable) {
      await trust?.syncAnnouncedDevices(
        jid: bare,
        announcedIds: {
          ...caps.peerDevices,
          ...?caps.classicList?.failures.keys,
        },
        omemo2: false,
      );
      for (final id in caps.peerDevices) {
        await fingerprintFor(
          bare,
          id,
          omemo2: false,
          classic: caps.classicList,
        );
      }
    }
    if (caps.pqReliable) {
      await trust?.syncAnnouncedDevices(
        jid: bare,
        announcedIds: caps.pqDevices,
        omemo2: true,
      );
      for (final id in caps.pqDevices) {
        await fingerprintFor(bare, id, omemo2: true);
      }
    }
  }

  Future<List<PeerFingerprintRow>> _peerRowsFromStore(
    String bare, {
    Map<(String, String), String>? pending,
  }) async {
    final trust = _fingerprintTrust;
    if (trust == null) return const [];
    final stored = await trust.identitiesFor(bare);
    final changes = pending ?? await trust.identityChanges();
    final pq = _pqOmemo;
    final rows = <PeerFingerprintRow>[];
    for (final r in stored) {
      if (r.fingerprint.isEmpty || r.deviceId == 0) continue;
      final display = r.omemo2 && pq != null
          ? await pq.hybridFingerprintFor(r.bareJid, r.fingerprint)
          : null;
      final previous = changes[(r.bareJid, r.fingerprint)];
      final oldDisplay = previous != null && r.omemo2 && pq != null
          ? await pq.hybridFingerprintFor(r.bareJid, previous)
          : null;
      rows.add(
        PeerFingerprintRow(
          previousFingerprint: oldDisplay ?? previous,
          peerJid: r.bareJid,
          deviceId: r.deviceId,
          fingerprint: r.fingerprint,
          omemo2: r.omemo2,
          trust: OmemoTrust.parse(r.trust),
          active: r.active,
          displayFingerprint: display,
        ),
      );
    }
    rows.sort((a, b) {
      final byActive = (b.active ? 1 : 0).compareTo(a.active ? 1 : 0);
      if (byActive != 0) return byActive;
      final byPeer = a.peerJid.compareTo(b.peerJid);
      if (byPeer != 0) return byPeer;
      final byStack = (a.omemo2 ? 1 : 0).compareTo(b.omemo2 ? 1 : 0);
      if (byStack != 0) return byStack;
      return a.deviceId.compareTo(b.deviceId);
    });
    return rows;
  }

  /// Fingerprints for a MUC: each occupant with a real JID (monocles trusts
  /// per member, not the room address). Always skips [excludeBareJid] / our
  /// own account so "their fingerprints" never lists this installation.
  Future<List<PeerFingerprintRow>> groupRows(
    Iterable<String> memberBareJids, {
    String? excludeBareJid,
    bool refreshFromNetwork = true,
  }) async {
    final skip = (excludeBareJid ?? _myJid())?.toLowerCase();
    final rows = <PeerFingerprintRow>[];
    final seen = <String>{};
    final pending = refreshFromNetwork
        ? null
        : await _fingerprintTrust?.identityChanges();
    for (final raw in memberBareJids) {
      final bare = JID.fromString(raw).toBare().toString();
      if (skip != null && bare.toLowerCase() == skip) continue;
      if (!seen.add(bare)) continue;
      rows.addAll(
        refreshFromNetwork
            ? await peerRows(bare)
            : await _peerRowsFromStore(bare, pending: pending),
      );
    }
    return rows;
  }

  /// Other devices on *our* bare JID (carbons recipients), excluding this
  /// installation's classic / OMEMO2 ids — monocles EditAccount own-keys list.
  ///
  /// Pass [refreshFromNetwork]: false to read stored identities only (Gajim
  /// `get_fingerprints`); the account profile refreshes in the background.
  Future<List<PeerFingerprintRow>> otherDevices({
    bool refreshFromNetwork = true,
    String? localOwner,
  }) async {
    final bare = _myJid() ?? localOwner;
    if (bare == null) return const [];
    final classicId = await _classicDeviceId();
    final pqId = _pqOmemo?.deviceId;
    final all = await peerRows(bare, refreshFromNetwork: refreshFromNetwork);
    return [
      for (final r in all)
        if (r.omemo2
            ? (pqId == null || r.deviceId != pqId)
            : (classicId == null || r.deviceId != classicId))
          r,
    ];
  }

  Future<void> verifyLegacy(String bare, String fingerprint) async {
    await _fingerprintTrust?.verifyLegacy(bare, fingerprint);
  }

  /// Set Gajim-style trust for one peer fingerprint.
  ///
  /// Does not rewrite historical `messages.enc_mode` (Gajim keeps the
  /// snapshot taken at send/receive).
  Future<void> setTrust({
    required String bareJid,
    required String fingerprint,
    required FingerprintTrust trust,
  }) async {
    final store = _fingerprintTrust;
    if (store == null) return;
    final bare = JID.fromString(bareJid).toBare().toString();
    await store.setTrust(bare, fingerprint, trust);
  }

  /// Delete one stored fingerprint, e.g. an inactive own device the user
  /// explicitly removed. Verified devices must be distrusted first in the UI.
  Future<void> remove({
    required String bareJid,
    required String fingerprint,
  }) async {
    final store = _fingerprintTrust;
    if (store == null) return;
    final bare = JID.fromString(bareJid).toBare().toString();
    await store.deleteIdentity(bare, fingerprint);
    _invalidate(JID.fromString(bare));
  }
}
