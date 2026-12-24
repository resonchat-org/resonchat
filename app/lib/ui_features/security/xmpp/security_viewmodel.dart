// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Fingerprints and per-device trust for one chat. Trust choices are staged
// locally and committed only when the user confirms with Done, matching
// monocles' TrustKeysActivity. The page itself only draws this state.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/own_fingerprints.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/xmpp/rooms.dart';

/// Loaded encryption page for one chat ([ChatRef.key]).
class SecurityUiState {
  const SecurityUiState({
    this.ownJid,
    this.deviceId,
    this.hybridFingerprint,
    this.legacyFingerprint,
    this.peerRows,
    this.peerLoading = true,
    this.peerRefreshing = false,
    this.peerError,
    this.isGroup = false,
    this.saving = false,
  });

  final String? ownJid;
  final int? deviceId;
  final String? hybridFingerprint;
  final String? legacyFingerprint;
  final List<PeerFingerprintRow>? peerRows;
  final bool peerLoading;

  /// Network refresh in flight after local rows were already shown.
  final bool peerRefreshing;
  final String? peerError;
  final bool isGroup;

  /// Committing staged trust decisions.
  final bool saving;

  SecurityUiState copyWith({
    List<PeerFingerprintRow>? peerRows,
    bool? peerLoading,
    bool? peerRefreshing,
    String? peerError,
    bool clearPeerError = false,
    bool? saving,
  }) {
    return SecurityUiState(
      ownJid: ownJid,
      deviceId: deviceId,
      hybridFingerprint: hybridFingerprint,
      legacyFingerprint: legacyFingerprint,
      peerRows: peerRows ?? this.peerRows,
      peerLoading: peerLoading ?? this.peerLoading,
      peerRefreshing: peerRefreshing ?? this.peerRefreshing,
      peerError: clearPeerError ? null : (peerError ?? this.peerError),
      isGroup: isGroup,
      saving: saving ?? this.saving,
    );
  }
}

final securityViewModelProvider = NotifierProvider.autoDispose
    .family<SecurityViewModel, SecurityUiState, String>(SecurityViewModel.new);

class SecurityViewModel extends Notifier<SecurityUiState> {
  SecurityViewModel(this.chatKey);
  final String chatKey;

  final Map<String, FingerprintTrust> _committedTrust = {};

  static String _rowKey(PeerFingerprintRow row) =>
      '${row.peerJid.toLowerCase()}|${row.omemo2}|${row.fingerprint}';

  @override
  SecurityUiState build() {
    Future<void>.microtask(load);
    return const SecurityUiState();
  }

  String get _peerBare => resolveChatKey(chatKey).jid;

  Future<void> load() async {
    final session = resolveChatKey(chatKey).session;
    final store = session.xmpp.deviceStore;
    final om = session.xmpp.omemo;
    final ownJid = session.account.userId.split('/').first;
    if (store == null || om == null) {
      state = SecurityUiState(ownJid: ownJid, peerLoading: false);
      return;
    }
    final device = await om.getDevice();
    final id = await device.deviceId;
    final fps = await loadOwnFingerprints(
      legacyDevice: device,
      hybrid: session.xmpp.bTrack?.hybridFingerprint,
    );
    final chat = await session.db.getChat(_peerBare);
    final isGroup = chat?.isGroup ?? false;

    Future<Set<String>> memberBares() async {
      final room = await ref.read(roomStateProvider(chatKey).future);
      final ownBare = session.xmpp.myJid?.toLowerCase();
      return {
        for (final o in room?.occupants ?? const [])
          if (o.realJid != null &&
              o.realJid!.isNotEmpty &&
              o.realJid!.toLowerCase() != ownBare)
            o.realJid!,
      };
    }

    _committedTrust.clear();
    // Own fingerprints first. Peer rows: SQLite immediately, then PEP
    // (Gajim `get_fingerprints` then live device-list updates).
    if (!ref.mounted) return;
    state = SecurityUiState(
      ownJid: ownJid,
      deviceId: id,
      isGroup: isGroup,
      hybridFingerprint: fps.hybrid.isEmpty ? null : fps.hybrid,
      legacyFingerprint: fps.legacy,
      peerRows: const [],
      peerLoading: true,
    );

    await loadFingerprintsLocalThenRefresh(
      loadLocal: () async {
        if (isGroup) {
          return session.xmpp.groupFingerprintRows(
            await memberBares(),
            refreshFromNetwork: false,
          );
        }
        return session.xmpp.peerFingerprintRowsLocal(_peerBare);
      },
      refresh: () async {
        if (isGroup) {
          return session.xmpp.groupFingerprintRows(await memberBares());
        }
        return session.xmpp.peerFingerprintRows(_peerBare);
      },
      onLocal: (rows) {
        _publishRows(rows, refreshing: true, clearError: true);
      },
      onRefreshed: (rows) {
        _publishRows(rows, refreshing: false, clearError: true);
      },
      onRefreshError: (e) {
        if (!ref.mounted) return;
        state = state.copyWith(peerRefreshing: false, peerError: e.toString());
      },
      disposed: () => !ref.mounted,
    );
  }

  /// Replace peer rows with a fresh snapshot while keeping any local trust
  /// choices staged before the network refresh landed.
  void _publishRows(
    List<PeerFingerprintRow> rows, {
    required bool refreshing,
    required bool clearError,
  }) {
    if (!ref.mounted) return;
    final staged = <String, FingerprintTrust>{};
    for (final row in state.peerRows ?? const <PeerFingerprintRow>[]) {
      final key = _rowKey(row);
      final base = _committedTrust[key];
      if (base != null && base != row.trust) staged[key] = row.trust;
    }
    for (final row in rows) {
      _committedTrust[_rowKey(row)] = row.trust;
    }
    state = state.copyWith(
      peerRows: [
        for (final row in rows)
          if (staged[_rowKey(row)] case final trust?)
            row.copyWith(trust: trust)
          else
            row,
      ],
      peerLoading: false,
      peerRefreshing: refreshing,
      clearPeerError: clearError,
    );
  }

  /// Stage a trust choice for [row]; persisted by [commitTrusts].
  void setPeerTrust(PeerFingerprintRow row, FingerprintTrust trust) {
    final rows = state.peerRows;
    if (rows == null) return;
    final key = _rowKey(row);
    state = state.copyWith(
      peerRows: [
        for (final r in rows)
          if (_rowKey(r) == key) r.copyWith(trust: trust) else r,
      ],
    );
  }

  /// Persist all staged trust choices. Returns false when saving failed.
  Future<bool> commitTrusts() async {
    if (state.saving) return false;
    final rows = state.peerRows ?? const <PeerFingerprintRow>[];
    final changes = [
      for (final row in rows)
        if ((_committedTrust[_rowKey(row)] ?? row.trust) != row.trust) row,
    ];
    if (changes.isEmpty) return true;
    state = state.copyWith(saving: true);
    try {
      final xmpp = resolveChatKey(chatKey).session.xmpp;
      for (final row in changes) {
        await xmpp.setPeerFingerprintTrust(
          bareJid: row.peerJid,
          fingerprint: row.fingerprint,
          trust: row.trust,
        );
      }
      for (final row in rows) {
        _committedTrust[_rowKey(row)] = row.trust;
      }
      if (ref.mounted) state = state.copyWith(saving: false);
      return true;
    } catch (_) {
      if (ref.mounted) state = state.copyWith(saving: false);
      return false;
    }
  }
}
