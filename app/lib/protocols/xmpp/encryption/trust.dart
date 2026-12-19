// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/messaging/security.dart';

/// OMEMO device policy and database representation.
extension OmemoTrust on FingerprintTrust {
  /// Wire form in `OmemoIdentities.trust` / `enc_mode` trust suffix.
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
