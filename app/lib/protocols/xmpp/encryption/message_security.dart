// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';

/// The token stored in `messages.enc_mode`.
///
/// Wire: [Track.stored], optional `:{trust}` (`OM:verified`, `PQ:blind`, …).
class EncModeToken {
  MessageSecurity get security => switch (track) {
    null => const MessageSecurity.failed(),
    Track.none => const MessageSecurity.plaintext(),
    final track => MessageSecurity.encrypted(
      track.scheme,
      trust: trust ?? FingerprintTrust.undecided,
    ),
  };

  const EncModeToken._(this.track, [this.trust]);

  static const none = EncModeToken._(Track.none);
  static const standard = EncModeToken._(Track.standard);
  static const pq = EncModeToken._(Track.pq);
  static const error = EncModeToken._(null);

  /// The track this token records, or null for [error].
  final Track? track;

  /// Snapshot of fingerprint trust when the message was stored, if known.
  final FingerprintTrust? trust;

  /// Wire form written to SQL.
  String get wire {
    if (track == null) return 'error';
    if (track == Track.none) return track!.stored;
    final base = track!.stored;
    final t = trust;
    if (t == null) return base;
    return '$base:${t.wire}';
  }

  /// The token for [track], optionally with a trust snapshot.
  static EncModeToken of(Track track, {FingerprintTrust? trust}) {
    if (track == Track.none || trust == null) {
      return switch (track) {
        Track.none => EncModeToken.none,
        Track.standard => EncModeToken.standard,
        Track.pq => EncModeToken.pq,
      };
    }
    return EncModeToken._(track, trust);
  }

  /// Gajim `encrypt_message`: outgoing OMEMO is always VERIFIED.
  static EncModeToken forOutgoing(Track track) {
    if (track == Track.none) return EncModeToken.none;
    return EncModeToken.of(track, trust: FingerprintTrust.verified);
  }

  /// Reads the stored track and its optional trust snapshot.
  static EncModeToken parse(String? value) {
    if (value == null || value.isEmpty) return EncModeToken.none;
    if (value == 'error') return EncModeToken.error;
    final colon = value.indexOf(':');
    final track = Track.fromStored(
      colon < 0 ? value : value.substring(0, colon),
    );
    final trust = colon < 0
        ? null
        : OmemoTrust.parse(value.substring(colon + 1));
    if (track == null) return EncModeToken.none;
    if (track == Track.none) return EncModeToken.none;
    return EncModeToken.of(track, trust: trust);
  }

  static const List<EncModeToken> values = [none, standard, pq, error];

  @override
  bool operator ==(Object other) =>
      other is EncModeToken && other.track == track && other.trust == trust;

  @override
  int get hashCode => Object.hash(track, trust);
}
