// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';

typedef ReviewTrustFn = Future<bool> Function(SendReview review);

/// Staged choices live for one confirmation, including manual refreshes.
/// Never transfer a choice to a reused device number or changed identity.
class ReviewChoices {
  final _trust = <FingerprintIdentity, (FingerprintTrust, FingerprintTrust)>{};
  bool remember = false;

  void stage(
    PeerFingerprintRow row,
    FingerprintTrust original,
    FingerprintTrust choice,
  ) {
    if (!row.trustChoices.contains(choice)) {
      return;
    }
    if (choice == original) {
      _trust.remove(row.identity);
    } else {
      _trust[row.identity] = (original, choice);
    }
  }

  FingerprintTrust? choice(PeerFingerprintRow row) {
    final saved = _trust[row.identity];
    return saved?.$1 == row.trust ? saved?.$2 : null;
  }
}

/// Only the roster and track shown to the sender may be approved.
class SendReview {
  const SendReview({
    required this.track,
    required this.members,
    required this.group,
    this.added = const {},
    this.keyless = const {},
    this.issues = const {},
    this.tokens = const {},
    this.available = const {},
    this.identities = const {},
    this.unavailableDecisions = const {},
    this.refresh,
    this.choices,
  });

  final ReviewChoices? choices;
  final KeyIssues issues;
  final Map<KeyTarget, (String, String?)> identities;

  /// Known keys that still need a decision despite a failed list or bundle.
  final Map<KeyTarget, String> unavailableDecisions;

  bool includes(PeerFingerprintRow row) {
    if (!row.active ||
        row.requiresVerification ||
        row.omemo2 != (track == Track.pqOmemo)) {
      return false;
    }
    if (unavailableDecisions[row.target] == row.fingerprint) return true;
    return !issues.containsKey(row.target) &&
        (identities.isEmpty || identities[row.target]?.$1 == row.fingerprint) &&
        (available.isEmpty ||
            available[row.peerJid]?.contains(row.deviceId) == true);
  }

  final Set<String> tokens;
  final Map<String, Set<int>> available;
  final Future<SendReview?> Function(String? only)? refresh;
  final Track track;
  final List<String> members;
  final bool group;
  final Set<String> added;
  final Set<String> keyless;
}

/// A missing list or bundle must never count as an empty device list.
class SendKeysUnavailable implements Exception {
  const SendKeysUnavailable();
}

class SendConsent {
  SendConsent(this.db, String target, Track track)
    : _suffix = '${track.stored}:${target.toLowerCase()}';
  final AccountDatabase db;
  final String _suffix;

  Future<Set<String>> _read(String name) async {
    final raw = await db.metadataDao.metaValue('$name:$_suffix');
    if (raw == null || raw.isEmpty) return {};
    try {
      return (jsonDecode(raw) as List).cast<String>().toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(String name, Set<String> value) => db.metadataDao
      .setMetaValue('$name:$_suffix', jsonEncode(value.toList()..sort()));

  Future<bool> hasRemindersDisabled() async =>
      (await _read('skipped_devices')).isNotEmpty;
  Future<void> rememberIssues(Set<String> tokens) =>
      _write('skipped_devices', tokens);
  Future<Set<String>> reconcileIssues(Set<String> current) async {
    return db.transaction(() async {
      final stored = await _read('skipped_devices');
      final remaining = stored.intersection(current);
      if (remaining.length != stored.length) await rememberIssues(remaining);
      return remaining;
    });
  }

  Future<List<String>> approvedMembers() async =>
      (await _read('encryption_members')).toList();

  Future<void> approve(Iterable<String> members) =>
      _write('encryption_members', members.toSet());

  Future<Set<String>> addedMembers(Set<String> members) async {
    final previous = await _read('encryption_members');
    if (!members.containsAll(previous)) {
      await approve(previous.intersection(members));
    }
    return members.difference(previous);
  }
}

/// Associate each result with exactly one owner and device on the selected
/// track. A remote device can exist before a valid identity has been saved.
class ReviewMember {
  ReviewMember(this.jid);
  final String jid;
  KeyIssue? listIssue;
  final devices = <int, ({PeerFingerprintRow? row, KeyIssue? issue})>{};

  int get ready => devices.values
      .where((d) => d.issue == null && d.row?.trust.allowsEncrypt == true)
      .length;
  bool get undecided => devices.values.any(
    (d) =>
        d.issue != KeyIssue.security &&
        d.row?.active == true &&
        d.row?.trust == FingerprintTrust.undecided,
  );
  bool get needsAttention =>
      listIssue != null ||
      undecided ||
      devices.values.any((d) => d.issue != null);
}

extension ReviewMembers on SendReview {
  List<ReviewMember> byMember(Iterable<PeerFingerprintRow> rows) {
    final owners = {for (final jid in members) jid: ReviewMember(jid)};
    ReviewMember owner(String jid) =>
        owners.putIfAbsent(jid, () => ReviewMember(jid));
    for (final entry in issues.entries) {
      final member = owner(entry.key.jid);
      final id = entry.key.device;
      if (id == null) {
        member.listIssue = entry.value;
      } else {
        member.devices[id] = (row: null, issue: entry.value);
      }
    }
    for (final row in rows) {
      if (row.omemo2 != (track == Track.pqOmemo)) continue;
      if (unavailableDecisions.containsKey(row.target)) {
        if (includes(row)) {
          final member = owner(row.peerJid);
          member.devices[row.deviceId] = (
            row: row,
            issue: issues[row.target] ?? member.listIssue,
          );
        }
        continue;
      }
      final issue = row.requiresVerification
          ? KeyIssue.security
          : issues[row.target];
      final inSnapshot =
          issues.containsKey(row.target) ||
          available[row.peerJid]?.contains(row.deviceId) == true;
      if (issue == null ? !includes(row) : !inSnapshot) continue;
      owner(row.peerJid).devices[row.deviceId] = (row: row, issue: issue);
    }
    for (final jid in keyless) {
      final member = owner(jid);
      if (member.devices.isEmpty) member.listIssue ??= KeyIssue.missing;
    }
    return owners.values.toList();
  }
}
