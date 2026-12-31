// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';

/// The token stored in `messages.enc_mode`.
///
/// Successful messages use [Track.stored] with optional trust. Failures use
/// `error`, `error:OM` or `error:PQ` and never expose a usable [track].
class EncModeToken {
  MessageSecurity get security => switch (track) {
    null => MessageSecurity.failed(
      _failedTrack?.scheme ?? EncryptionScheme.unknown,
    ),
    Track.none => const MessageSecurity.plaintext(),
    final track => MessageSecurity.encrypted(
      track.scheme,
      trust: trust ?? FingerprintTrust.undecided,
    ),
  };

  const EncModeToken._(this.track, [this.trust]) : _failedTrack = null;
  const EncModeToken._failed(this._failedTrack) : track = null, trust = null;

  final Track? _failedTrack;

  static const none = EncModeToken._(Track.none);
  static const omemo = EncModeToken._(Track.omemo);
  static const pqOmemo = EncModeToken._(Track.pqOmemo);
  static const error = EncModeToken._failed(null);

  static const _omemoError = EncModeToken._failed(Track.omemo);
  static const _pqOmemoError = EncModeToken._failed(Track.pqOmemo);

  static EncModeToken failed(Track? track) => switch (track) {
    Track.omemo => _omemoError,
    Track.pqOmemo => _pqOmemoError,
    _ => error,
  };

  static final _failures = {
    for (final token in values)
      if (token.track == null) token.wire: token,
  };

  static Iterable<String> get failureWires => _failures.keys;

  /// The track this token records, or null on failure.
  final Track? track;

  /// Snapshot of fingerprint trust when the message was stored, if known.
  final FingerprintTrust? trust;

  /// Wire form written to SQL.
  String get wire {
    if (track == null) {
      return _failedTrack == null ? 'error' : 'error:${_failedTrack.stored}';
    }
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
        Track.omemo => EncModeToken.omemo,
        Track.pqOmemo => EncModeToken.pqOmemo,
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
    if (_failures[value] case final failure?) return failure;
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

  static const List<EncModeToken> values = [
    none,
    omemo,
    pqOmemo,
    error,
    _omemoError,
    _pqOmemoError,
  ];

  @override
  bool operator ==(Object other) =>
      other is EncModeToken &&
      other.track == track &&
      other.trust == trust &&
      other._failedTrack == _failedTrack;

  @override
  int get hashCode => Object.hash(track, trust, _failedTrack);
}

/// Whether a stored `enc_mode` token records a PQ-protected message,
/// including a failed PQ attempt. Unknown or legacy tokens are not PQ
/// evidence.
bool isPqProtectedWire(String wire) =>
    wire == EncModeToken.failed(Track.pqOmemo).wire ||
    EncModeToken.parse(wire).track == Track.pqOmemo;
