// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Ordered from least to most trusted for multi-device messages.
enum FingerprintTrust { untrusted, undecided, blind, verified }

/// The protection recorded for a message, including unknown encrypted formats.
enum EncryptionScheme {
  plaintext('NO'),
  omemo('OM'),
  pqOmemo('O2'),
  megolm('Megolm'),
  unknown('ERR');

  const EncryptionScheme(this.label);
  final String label;

  bool get enabled => this != plaintext && this != unknown;
}

/// Protection of the displayed message, independent of current chat settings.
class MessageSecurity {
  const MessageSecurity.plaintext()
    : scheme = EncryptionScheme.plaintext,
      trust = null,
      decryptionFailed = false;
  const MessageSecurity.encrypted(this.scheme, {this.trust})
    : assert(
        scheme != EncryptionScheme.plaintext &&
            scheme != EncryptionScheme.unknown,
      ),
      decryptionFailed = false;
  const MessageSecurity.failed([this.scheme = EncryptionScheme.unknown])
    : assert(scheme != EncryptionScheme.plaintext),
      trust = null,
      decryptionFailed = true;

  final EncryptionScheme scheme;

  /// Device trust snapshot, when the protocol reports one.
  final FingerprintTrust? trust;
  final bool decryptionFailed;
  bool get plaintext => scheme == EncryptionScheme.plaintext;
  String get label => scheme.label;
}
