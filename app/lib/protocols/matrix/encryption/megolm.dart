// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/security.dart';

MessageSecurity matrixMessageSecurity(mx.Event display) {
  if (display.type == mx.EventTypes.Encrypted) {
    return const MessageSecurity.failed(EncryptionScheme.megolm);
  }
  return display.originalSource?.type == mx.EventTypes.Encrypted
      ? const MessageSecurity.encrypted(EncryptionScheme.megolm)
      : const MessageSecurity.plaintext();
}

void requireEncryptionIfNeeded(mx.Room room) {
  if (room.encrypted && !room.client.encryptionEnabled) {
    throw StateError('Encryption unavailable');
  }
}
