// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/ui_features/chat/message/message_security.dart';

void main() {
  test('OMEMO variants reserve the trust warning for untrusted devices', () {
    final icons = <IconData>{const MessageSecurity.plaintext().icon};
    for (final scheme in [EncryptionScheme.omemo, EncryptionScheme.pqOmemo]) {
      for (final trust in FingerprintTrust.values) {
        final security = MessageSecurity.encrypted(scheme, trust: trust);
        expect(security.emphasizeWarning, trust == FingerprintTrust.untrusted);
        icons.add(security.icon);
      }
    }
    expect(icons, hasLength(9));
  });

  test('Megolm distinguishes a decrypted message from a missing key', () {
    const encrypted = MessageSecurity.encrypted(EncryptionScheme.megolm);
    const missingKey = MessageSecurity.failed(EncryptionScheme.megolm);
    expect(encrypted.label, 'OLM');
    expect(encrypted.icon, Icons.lock_outline);
    expect(encrypted.emphasizeWarning, isFalse);
    expect(missingKey.icon, Icons.error_outline);
    expect(missingKey.emphasizeWarning, isTrue);
  });
}
