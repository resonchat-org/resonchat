// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Fingerprints and per-device trust for one chat. The page only draws this
// state and copies text to the clipboard.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/own_fingerprints.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/xmpp/rooms.dart';

/// Loaded encryption page for one chat ([ChatRef.key]).
class SecurityUiState {
  const SecurityUiState({
    this.deviceId,
    this.hybridFingerprint,
    this.legacyFingerprint,
    this.peerRows,
    this.peerLoading = true,
    this.peerRefreshing = false,
    this.peerError,
    this.isGroup = false,
  });

  final int? deviceId;
  final String? hybridFingerprint;
  final String? legacyFingerprint;
  final List<PeerFingerprintRow>? peerRows;
  final bool peerLoading;

  /// Network refresh in flight after local rows were already shown.
  final bool peerRefreshing;
  final String? peerError;
  final bool isGroup;

  SecurityUiState copyWith({
    List<PeerFingerprintRow>? peerRows,
    bool? peerLoading,
    bool? peerRefreshing,
    String? peerError,
    bool clearPeerError = false,
  }) {
    return SecurityUiState(
      deviceId: deviceId,
      hybridFingerprint: hybridFingerprint,
      legacyFingerprint: legacyFingerprint,
      peerRows: peerRows ?? this.peerRows,
      peerLoading: peerLoading ?? this.peerLoading,
      peerRefreshing: peerRefreshing ?? this.peerRefreshing,
      peerError: clearPeerError ? null : (peerError ?? this.peerError),
      isGroup: isGroup,
    );
  }
}

final securityViewModelProvider = NotifierProvider.autoDispose
    .family<SecurityViewModel, SecurityUiState, String>(SecurityViewModel.new);

class SecurityViewModel extends Notifier<SecurityUiState> {
  SecurityViewModel(this.chatKey);
  final String chatKey;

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
    if (store == null || om == null) {
      state = const SecurityUiState(peerLoading: false);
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

    // Own fingerprints first. Peer rows: SQLite immediately, then PEP
    // (Gajim `get_fingerprints` then live device-list updates).
    if (!ref.mounted) return;
    state = SecurityUiState(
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
        state = state.copyWith(
          peerRows: rows,
          peerLoading: false,
          peerRefreshing: true,
          clearPeerError: true,
        );
      },
      onRefreshed: (rows) {
        state = state.copyWith(
          peerRows: rows,
          peerRefreshing: false,
          clearPeerError: true,
        );
      },
      onRefreshError: (e) {
        state = state.copyWith(peerRefreshing: false, peerError: e.toString());
      },
      disposed: () => !ref.mounted,
    );
  }

  Future<void> setPeerTrust(
    PeerFingerprintRow row,
    FingerprintTrust trust,
  ) async {
    final xmpp = resolveChatKey(chatKey).session.xmpp;
    await xmpp.setPeerFingerprintTrust(
      bareJid: row.peerJid,
      fingerprint: row.fingerprint,
      trust: trust,
    );
    if (!ref.mounted) return;
    final rows = state.peerRows;
    if (rows == null) return;
    state = state.copyWith(
      peerRows: [
        for (final r in rows)
          if (r.fingerprint == row.fingerprint &&
              r.omemo2 == row.omemo2 &&
              r.peerJid == row.peerJid)
            r.copyWith(trust: trust)
          else
            r,
      ],
    );
  }
}
