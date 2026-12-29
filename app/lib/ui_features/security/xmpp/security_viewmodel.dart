// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Fingerprints and per-device trust for one chat. Trust choices are staged
// locally and committed only when the user confirms with Done, matching
// monocles' TrustKeysActivity. The page itself only draws this state.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/own_fingerprints.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/xmpp/encryption.dart';

/// Loaded encryption page for one chat ([ChatRef.key]).
class SecurityUiState {
  const SecurityUiState({
    this.ownJid,
    this.deviceId,
    this.hybridFingerprint,
    this.legacyFingerprint,
    this.ownRows,
    this.peerRows,
    this.groupMembers = const [],
    this.acceptedKeyless = const {},
    this.peerMutualPresence = true,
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

  /// Other devices on our own bare JID (carbons recipients).
  final List<PeerFingerprintRow>? ownRows;
  final List<PeerFingerprintRow>? peerRows;

  /// Real bare JIDs of group members, including keyless ones.
  final List<String> groupMembers;

  /// Keyless group members the user agreed to send without.
  final Set<String> acceptedKeyless;

  /// False when a 1:1 peer or any group member lacks mutual presence.
  final bool peerMutualPresence;
  final bool peerLoading;

  /// Network refresh in flight after local rows were already shown.
  final bool peerRefreshing;
  final String? peerError;
  final bool isGroup;

  /// Committing staged trust decisions.
  final bool saving;

  SecurityUiState copyWith({
    List<PeerFingerprintRow>? ownRows,
    List<PeerFingerprintRow>? peerRows,
    Set<String>? acceptedKeyless,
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
      ownRows: ownRows ?? this.ownRows,
      peerRows: peerRows ?? this.peerRows,
      groupMembers: groupMembers,
      acceptedKeyless: acceptedKeyless ?? this.acceptedKeyless,
      peerMutualPresence: peerMutualPresence,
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

final sendReviewProvider = NotifierProvider.autoDispose
    .family<SecurityViewModel, SecurityUiState, (String, SendReview)>(
      (key) => SecurityViewModel(key.$1, review: key.$2),
    );

class SecurityViewModel extends Notifier<SecurityUiState> {
  SecurityViewModel(this.chatKey, {this.review});
  final SendReview? review;
  final String chatKey;

  final Map<String, FingerprintTrust> _committedTrust = {};
  Set<String> _initialExcluded = {};
  bool canExclude(String jid) =>
      (review?.keyless ?? _initialExcluded).contains(jid);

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
      hybrid: session.xmpp.pqOmemo?.hybridFingerprint,
    );
    final chat = await session.db.getChat(_peerBare);
    final isGroup = review?.group ?? chat?.isGroup ?? false;
    final members = isGroup
        ? review?.members ?? await session.xmpp.encryptionMembers(_peerBare)
        : const <String>[];
    var mutual = true;
    if (!isGroup) {
      mutual =
          (await session.db.rosterEntry(_peerBare))?.subscription == 'both';
    } else {
      for (final member in members) {
        final row = await session.db.rosterEntry(member);
        if (row?.subscription != 'both') {
          mutual = false;
          break;
        }
      }
    }

    if (!ref.mounted) return;
    final accepted =
        review?.excluded ??
        (isGroup
            ? await GroupConsent(
                session.db,
                _peerBare,
                await ref.read(chatTrackProvider(chatKey).future),
              ).excluded()
            : <String>{});

    _initialExcluded = accepted;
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
      ownRows: const [],
      peerRows: const [],
      groupMembers: members,
      acceptedKeyless: accepted,
      peerMutualPresence: mutual,
      peerLoading: true,
    );

    // The send path has already fetched exactly this track. Do not race
    // its decision with a second fetch of both tracks.
    if (review != null) {
      try {
        final own = await session.xmpp.fingerprints.otherDevices(
          refreshFromNetwork: false,
        );
        final peers = await session.xmpp.fingerprints.groupRows(
          review!.members,
          refreshFromNetwork: false,
        );
        if (!ref.mounted) return;
        state = state.copyWith(ownRows: _mergeRows(own, null));
        _publishPeerRows(peers, refreshing: false, clearError: true);
      } catch (error) {
        if (ref.mounted) {
          state = state.copyWith(
            peerLoading: false,
            peerError: error.toString(),
          );
        }
      }
      return;
    }
    unawaited(_loadOwnDevices(session.xmpp));

    await loadFingerprintsLocalThenRefresh(
      loadLocal: () async {
        if (isGroup) {
          return session.xmpp.fingerprints.groupRows(
            members,
            refreshFromNetwork: false,
          );
        }
        return session.xmpp.fingerprints.peerRows(
          _peerBare,
          refreshFromNetwork: false,
        );
      },
      refresh: () async {
        if (isGroup) {
          return session.xmpp.fingerprints.groupRows(members);
        }
        return session.xmpp.fingerprints.peerRows(_peerBare);
      },
      onLocal: (rows) {
        _publishPeerRows(rows, refreshing: true, clearError: true);
      },
      onRefreshed: (rows) {
        _publishPeerRows(rows, refreshing: false, clearError: true);
      },
      onRefreshError: (e) {
        if (!ref.mounted) return;
        state = state.copyWith(peerRefreshing: false, peerError: e.toString());
      },
      disposed: () => !ref.mounted,
    );
  }

  Future<void> _loadOwnDevices(XmppService xmpp) async {
    try {
      final local = await xmpp.fingerprints.otherDevices(
        refreshFromNetwork: false,
      );
      if (!ref.mounted) return;
      state = state.copyWith(ownRows: _mergeRows(local, state.ownRows));
      final fresh = await xmpp.fingerprints.otherDevices();
      if (!ref.mounted) return;
      state = state.copyWith(ownRows: _mergeRows(fresh, state.ownRows));
    } catch (_) {}
  }

  /// Merge a fresh snapshot while keeping local trust choices staged before
  /// an asynchronous refresh landed.
  List<PeerFingerprintRow> _mergeRows(
    List<PeerFingerprintRow> incoming,
    List<PeerFingerprintRow>? current,
  ) {
    final staged = <String, FingerprintTrust>{};
    for (final row in current ?? const <PeerFingerprintRow>[]) {
      final key = _rowKey(row);
      final base = _committedTrust[key];
      if (base != null && base != row.trust) staged[key] = row.trust;
    }
    for (final row in incoming) {
      _committedTrust[_rowKey(row)] = row.trust;
    }
    return [
      for (final row in incoming)
        if (staged[_rowKey(row)] case final trust?)
          row.copyWith(trust: trust)
        else
          row,
    ];
  }

  void _publishPeerRows(
    List<PeerFingerprintRow> rows, {
    required bool refreshing,
    required bool clearError,
  }) {
    if (!ref.mounted) return;
    state = state.copyWith(
      peerRows: _mergeRows(rows, state.peerRows),
      peerLoading: false,
      peerRefreshing: refreshing,
      clearPeerError: clearError,
    );
  }

  /// Stage a trust choice for [row]; persisted by [commitTrusts].
  void setPeerTrust(PeerFingerprintRow row, FingerprintTrust trust) {
    final key = _rowKey(row);
    List<PeerFingerprintRow>? update(List<PeerFingerprintRow>? rows) {
      if (rows == null) return null;
      return [
        for (final r in rows)
          if (_rowKey(r) == key) r.copyWith(trust: trust) else r,
      ];
    }

    state = state.copyWith(
      peerRows: update(state.peerRows),
      ownRows: update(state.ownRows),
    );
  }

  /// Stage the MUC "send without this participant" consent for [jid].
  void setKeylessAccepted(String jid, bool accepted) {
    final next = {...state.acceptedKeyless};
    if (accepted) {
      next.add(jid);
    } else {
      next.remove(jid);
    }
    state = state.copyWith(acceptedKeyless: next);
  }

  /// Remove one inactive own device fingerprint from storage.
  Future<bool> removeOwnDevice(PeerFingerprintRow row) async {
    if (row.trust == FingerprintTrust.verified) return false;
    try {
      await resolveChatKey(chatKey).session.xmpp.fingerprints
          .remove(bareJid: row.peerJid, fingerprint: row.fingerprint);
      _committedTrust.remove(_rowKey(row));
      if (ref.mounted) {
        state = state.copyWith(
          ownRows: [
            for (final r in state.ownRows ?? const <PeerFingerprintRow>[])
              if (_rowKey(r) != _rowKey(row)) r,
          ],
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Persist all staged trust choices and keyless-group consents.
  Future<bool> commitTrusts({required Track track}) async {
    if (state.saving) return false;
    final rows = [...?state.peerRows, ...?state.ownRows];
    final changes = [
      for (final row in rows)
        if ((_committedTrust[_rowKey(row)] ?? row.trust) != row.trust) row,
    ];
    final plugin = resolveChatKey(chatKey);
    final session = plugin.session;
    final nextAccepted = state.acceptedKeyless.intersection(
      review?.keyless ?? _initialExcluded,
    );
    final removed = _initialExcluded.difference(nextAccepted);
    if (changes.isEmpty && review == null && removed.isEmpty) return true;

    state = state.copyWith(saving: true);
    try {
      final xmpp = session.xmpp;
      for (final row in changes) {
        await xmpp.fingerprints.setTrust(
          bareJid: row.peerJid,
          fingerprint: row.fingerprint,
          trust: row.trust,
        );
      }
      if (state.isGroup && (review != null || removed.isNotEmpty)) {
        final consent = GroupConsent(session.db, _peerBare, track);
        await consent.saveExcluded(
          review != null
              ? nextAccepted
              : (await consent.excluded()).difference(removed),
        );
      }
      for (final row in rows) {
        _committedTrust[_rowKey(row)] = row.trust;
      }
      if (ref.mounted) {
        state = state.copyWith(saving: false, acceptedKeyless: nextAccepted);
      }
      return true;
    } catch (_) {
      if (ref.mounted) state = state.copyWith(saving: false);
      return false;
    }
  }
}
