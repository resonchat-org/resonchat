// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/ui_features/chat/message/message_security.dart';

void main() {
  test('OMEMO variants distinguish trust levels and share a warning for undecided and untrusted devices', () {
    final icons = <IconData>{const MessageSecurity.plaintext().icon};
    for (final scheme in [EncryptionScheme.omemo, EncryptionScheme.pqOmemo]) {
      IconData icon(FingerprintTrust trust) =>
          MessageSecurity.encrypted(scheme, trust: trust).icon;
      expect(
        icon(FingerprintTrust.undecided),
        icon(FingerprintTrust.untrusted),
      );
      icons.addAll(FingerprintTrust.values.map(icon));
    }
    expect(icons, hasLength(7));
  });

  test('Megolm distinguishes a decrypted message from a missing key', () {
    const encrypted = MessageSecurity.encrypted(EncryptionScheme.megolm);
    const missingKey = MessageSecurity.failed(EncryptionScheme.megolm);
    expect(encrypted.label, 'OLM');
    expect(encrypted.icon, Icons.lock);
    expect(encrypted.emphasizeWarning, isFalse);
    expect(missingKey.icon, Icons.error_outline);
    expect(missingKey.emphasizeWarning, isTrue);
  });
}
