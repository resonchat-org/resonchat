// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Fingerprints and per-device trust for one chat. Trust choices are staged
// locally and committed only when the user confirms with Done, matching
// monocles' TrustKeysActivity. The page itself only draws this state.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/chat_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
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
    this.issues = const {},
    this.canReset = false,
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

  final KeyIssues issues;
  final bool canReset;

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
    KeyIssues? issues,
    bool? canReset,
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
      issues: issues ?? this.issues,
      canReset: canReset ?? this.canReset,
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

  final _committedTrust = <FingerprintIdentity, FingerprintTrust>{};

  @override
  SecurityUiState build() {
    Future<void>.microtask(load);
    return const SecurityUiState();
  }

  late final _security = _bind();

  XmppChatSecurity _bind() {
    final (:session, :jid) = resolveChatKey(chatKey);
    return XmppChatSecurity(session, jid);
  }

  String get _peerBare => _security.peer;

  Future<void> load() async {
    final ownJid = _security.ownJid;
    final profile = await _security.load(review);
    if (!ref.mounted) return;
    if (profile == null) {
      state = SecurityUiState(ownJid: ownJid, peerLoading: false);
      return;
    }
    final (:id, :fps, :isGroup, :members, :mutual) = profile;
    _committedTrust.clear();
    state = SecurityUiState(
      ownJid: ownJid,
      deviceId: id,
      isGroup: isGroup,
      hybridFingerprint: fps.hybrid.isEmpty ? null : fps.hybrid,
      legacyFingerprint: fps.legacy.isEmpty ? null : fps.legacy,
      ownRows: const [],
      peerRows: const [],
      groupMembers: members,
      issues: review?.issues ?? const {},
      peerMutualPresence: mutual,
      peerLoading: true,
    );

    // The send path has already fetched exactly this track. Do not race
    // its decision with a second fetch of both tracks.
    if (review != null) {
      try {
        final own = await _security.fingerprints.otherDevices(
          refreshFromNetwork: false,
          localOwner: ownJid,
        );
        final peers = await _security.fingerprints.groupRows(
          review!.members,
          excludeBareJid: ownJid,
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
    unawaited(_loadOwnDevices());

    await loadFingerprintsLocalThenRefresh(
      loadLocal: () async {
        if (isGroup) {
          return _security.fingerprints.groupRows(
            members,
            refreshFromNetwork: false,
          );
        }
        return _security.fingerprints.peerRows(
          _peerBare,
          refreshFromNetwork: false,
        );
      },
      refresh: () async {
        if (isGroup) {
          return _security.fingerprints.groupRows(members);
        }
        return _security.fingerprints.peerRows(_peerBare);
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
    if (ref.mounted) {
      await _updateIssues(await ref.read(chatTrackProvider(chatKey).future));
    }
  }

  Future<void> _loadOwnDevices() async {
    try {
      final local = await _security.fingerprints.otherDevices(
        refreshFromNetwork: false,
      );
      if (!ref.mounted) return;
      state = state.copyWith(ownRows: _mergeRows(local, state.ownRows));
      final fresh = await _security.fingerprints.otherDevices();
      if (!ref.mounted) return;
      state = state.copyWith(ownRows: _mergeRows(fresh, state.ownRows));
    } catch (_) {}
  }

  List<PeerFingerprintRow> _mergeRows(
    List<PeerFingerprintRow> incoming,
    List<PeerFingerprintRow>? current, {
    Set<String>? refreshedOwners,
  }) => mergeFingerprintRows(
    incoming,
    current: current,
    committed: _committedTrust,
    review: review,
    refreshedOwners: refreshedOwners,
  );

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
    final key = row.identity;
    if (!row.trustChoices.contains(trust) ||
        (review != null && !review!.includes(row))) {
      return;
    }
    review?.choices?.stage(row, _committedTrust[key] ?? row.trust, trust);
    List<PeerFingerprintRow>? update(List<PeerFingerprintRow>? rows) {
      if (rows == null) return null;
      return [
        for (final r in rows)
          if (r.identity == key) r.copyWith(trust: trust) else r,
      ];
    }

    state = state.copyWith(
      peerRows: update(state.peerRows),
      ownRows: update(state.ownRows),
    );
  }

  Future<void> refresh(Track track, {String? only}) async {
    if (state.peerRefreshing || state.saving || state.peerLoading) return;
    final members = state.isGroup ? state.groupMembers : [_peerBare];
    state = state.copyWith(peerRefreshing: true, clearPeerError: true);
    try {
      final owners = only == null ? {...members, ?state.ownJid} : {only};
      final peers = await _security.refresh(owners);
      if (!ref.mounted) return;
      state = state.copyWith(
        peerRows: _mergeRows(peers, state.peerRows, refreshedOwners: owners),
        clearPeerError: true,
      );
      if (owners.contains(state.ownJid)) await _loadOwnDevices();
      if (ref.mounted) await _updateIssues(track);
    } catch (_) {
      if (ref.mounted) state = state.copyWith(peerError: 'refresh');
    } finally {
      if (ref.mounted) state = state.copyWith(peerRefreshing: false);
    }
  }

  Future<void> _updateIssues(Track track) async {
    final issues = _security.issues(track, state.groupMembers);
    final reset = await _security.consent(track).hasRemindersDisabled();
    if (ref.mounted) {
      state = state.copyWith(issues: issues, canReset: reset);
    }
  }

  Future<void> restoreReminders(Track track) async {
    await _security.consent(track).rememberIssues({});
    if (ref.mounted) state = state.copyWith(canReset: false);
  }

  /// Remove one inactive own device fingerprint from storage.
  Future<bool> removeOwnDevice(PeerFingerprintRow row) async {
    if (row.trust == FingerprintTrust.verified) return false;
    try {
      await _security.fingerprints.remove(
        bareJid: row.peerJid,
        fingerprint: row.fingerprint,
      );
      _committedTrust.remove(row.identity);
      if (ref.mounted) {
        state = state.copyWith(
          ownRows: [
            for (final r in state.ownRows ?? const <PeerFingerprintRow>[])
              if (r.identity != row.identity) r,
          ],
        );
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Persist all staged trust choices and keyless-group consents.
  Future<bool> commitTrusts({
    required Track track,
    bool remember = false,
  }) async {
    if (state.saving) return false;
    final rows = [...?state.peerRows, ...?state.ownRows];
    final changes = [
      for (final row in rows)
        if ((review?.includes(row) ?? true) &&
            (_committedTrust[row.identity] ?? row.trust) != row.trust)
          row,
    ];
    if (changes.isEmpty && !remember) return true;
    state = state.copyWith(saving: true);
    try {
      await _security.commit(
        changes,
        _committedTrust,
        track,
        remember ? review : null,
      );
      for (final row in rows) {
        _committedTrust[row.identity] = row.trust;
      }
      if (ref.mounted) {
        state = state.copyWith(saving: false);
      }
      return true;
    } catch (_) {
      if (ref.mounted) state = state.copyWith(saving: false);
      return false;
    }
  }
}

/// Keep unsaved choices only while the underlying trust remains unchanged.
/// Rows outside a partial refresh are UI state, never a persisted snapshot.
List<PeerFingerprintRow> mergeFingerprintRows(
  List<PeerFingerprintRow> incoming, {
  required List<PeerFingerprintRow>? current,
  required Map<FingerprintIdentity, FingerprintTrust> committed,
  SendReview? review,
  Set<String>? refreshedOwners,
}) {
  final result = <PeerFingerprintRow>[];
  final staged = <FingerprintIdentity, FingerprintTrust>{};
  for (final row in current ?? const <PeerFingerprintRow>[]) {
    if (refreshedOwners != null && !refreshedOwners.contains(row.peerJid)) {
      result.add(row);
      continue;
    }
    final base = committed[row.identity];
    if (base != null && base != row.trust) staged[row.identity] = row.trust;
  }
  for (final row in incoming) {
    final key = row.identity;
    final previous = committed[key];
    committed[key] = row.trust;
    if (row.requiresVerification || (review != null && !review.includes(row))) {
      result.add(row);
      continue;
    }
    final local = previous == row.trust ? staged[key] : null;
    final choice = local ?? review?.choices?.choice(row);
    result.add(choice == null ? row : row.copyWith(trust: choice));
  }
  return result;
}
