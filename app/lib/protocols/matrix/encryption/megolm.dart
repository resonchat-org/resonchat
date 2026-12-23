// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/security.dart';

/// Reads protection from the original event behind [display].
///
/// An event still wrapped as encrypted represents a decryption failure.
MessageSecurity matrixMessageSecurity(mx.Event display) {
  if (display.type == mx.EventTypes.Encrypted) {
    return const MessageSecurity.failed(EncryptionScheme.megolm);
  }
  return display.originalSource?.type == mx.EventTypes.Encrypted
      ? const MessageSecurity.encrypted(EncryptionScheme.megolm)
      : const MessageSecurity.plaintext();
}

/// Throws [StateError] if [room] requires encryption but the SDK lacks it.
void requireEncryptionIfNeeded(mx.Room room) {
  if (room.encrypted && !room.client.encryptionEnabled) {
    throw StateError('Encryption unavailable');
  }
}
