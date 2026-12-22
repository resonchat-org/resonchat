// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';

extension SchemePresentation on EncryptionScheme {
  String localizedDescription(AppLocalizations l10n) => switch (this) {
    EncryptionScheme.plaintext => l10n.trackDescriptionNone,
    EncryptionScheme.omemo => l10n.trackDescriptionStandard,
    EncryptionScheme.pqOmemo => l10n.trackDescriptionPq,
    EncryptionScheme.megolm => l10n.matrixEncrypted,
    EncryptionScheme.unknown => l10n.unableToDecrypt,
  };

  /// Leading phrase of [localizedDescription] (before the em dash), for
  /// compact UI such as the chat AppBar subtitle.
  String localizedShortLabel(AppLocalizations l10n) {
    final full = localizedDescription(l10n);
    final i = full.indexOf('—');
    return i > 0 ? full.substring(0, i).trim() : full;
  }
}

extension MessageSecurityPresentation on MessageSecurity {
  bool get emphasizeWarning =>
      plaintext ||
      decryptionFailed ||
      trust == FingerprintTrust.undecided ||
      trust == FingerprintTrust.untrusted;

  IconData get icon {
    if (decryptionFailed) {
      return scheme == EncryptionScheme.megolm
          ? Icons.lock_reset
          : Icons.error_outline;
    }
    if (plaintext) return Icons.lock_open;
    final om = scheme == EncryptionScheme.omemo;
    return switch (trust) {
      null => Icons.lock,
      FingerprintTrust.verified =>
        om ? Icons.verified_user_outlined : Icons.verified_user,
      FingerprintTrust.blind => om ? Icons.shield_outlined : Icons.shield,
      FingerprintTrust.undecided || FingerprintTrust.untrusted =>
        om ? Icons.remove_moderator_outlined : Icons.remove_moderator,
    };
  }

  String tooltip(AppLocalizations l10n) {
    if (decryptionFailed) {
      return scheme == EncryptionScheme.megolm
          ? l10n.matrixDecryptionFailed
          : l10n.unableToDecrypt;
    }
    final name = scheme.localizedShortLabel(l10n);
    final trustLabel = switch (trust) {
      null => null,
      FingerprintTrust.verified => l10n.fingerprintTrustVerified,
      FingerprintTrust.blind => l10n.fingerprintTrustBlind,
      FingerprintTrust.undecided => l10n.fingerprintTrustUndecided,
      FingerprintTrust.untrusted => l10n.fingerprintTrustUntrusted,
    };
    return trustLabel == null ? name : '$name — $trustLabel';
  }
}
