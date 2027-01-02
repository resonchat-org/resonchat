// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';

extension SchemePresentation on EncryptionScheme {
  IconData get icon => switch (this) {
    EncryptionScheme.plaintext => Icons.lock_open_outlined,
    EncryptionScheme.omemo || EncryptionScheme.megolm => Icons.lock_outline,
    EncryptionScheme.pqOmemo => Icons.lock,
    EncryptionScheme.unknown => Icons.error_outline,
  };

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
      plaintext || decryptionFailed || trust == FingerprintTrust.untrusted;

  IconData get icon {
    if (decryptionFailed) return Icons.error_outline;
    final pq = scheme == EncryptionScheme.pqOmemo;
    return switch (trust) {
      null || FingerprintTrust.blind => scheme.icon,
      FingerprintTrust.verified =>
        pq ? Icons.enhanced_encryption : Icons.enhanced_encryption_outlined,
      FingerprintTrust.undecided =>
        pq ? Icons.lock_clock : Icons.lock_clock_outlined,
      FingerprintTrust.untrusted =>
        pq ? Icons.no_encryption : Icons.no_encryption_outlined,
    };
  }

  String tooltip(AppLocalizations l10n) {
    if (decryptionFailed) return l10n.unableToDecrypt;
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
