// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/security.dart';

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
