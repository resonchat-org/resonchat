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

class MatrixNoEligibleDevice implements Exception {
  const MatrixNoEligibleDevice();
}

/// Let the SDK fetch missing participants, rotate Megolm and distribute keys
/// before creating a local echo or uploading media. It checks again at send.
Future<void> prepareMatrixSend(mx.Room room) async {
  if (!room.encrypted) return;
  final client = room.client;
  final encryption = client.encryption;
  if (!client.encryptionEnabled || encryption == null) {
    throw StateError('Encryption unavailable');
  }
  await encryption.keyManager.prepareOutboundGroupSession(room.id);
  final peer = room.directChatMatrixID;
  if (peer == null || peer == client.userID) return;
  final devices = client.userDeviceKeys[peer];
  if (devices == null || devices.outdated) {
    throw StateError('Device list unavailable');
  }
  if (!devices.deviceKeys.values.any(
    (key) => key.isValid && key.encryptToDevice,
  )) {
    throw const MatrixNoEligibleDevice();
  }
}
