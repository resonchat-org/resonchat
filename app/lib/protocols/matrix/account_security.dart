// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;

typedef RecoveryState = ({
  bool connected,
  bool initialized,
  bool keyBackupEnabled,
  bool crossSigningEnabled,
});

/// Manages other Matrix devices and recovery for the current SDK client.
class MatrixAccountSecurity {
  MatrixAccountSecurity(this.client);
  final mx.Client client;

  Future<KeyVerification> verifyUser(mx.UserId user) async {
    await client.updateUserDeviceKeys(additionalUsers: {user});
    final keys = client.userDeviceKeys[user];
    if (keys == null) throw StateError('Missing device keys');
    return keys.startVerification(newDirectChatEnableEncryption: true);
  }

  Future<String?> deviceName() async {
    if (deviceId.isEmpty) return null;
    return (await client.getDevice(mx.DeviceId(deviceId))).displayName;
  }

  /// Queue the local keys for backup once the user has saved the recovery key.
  Future<void> queueKeyBackup() async {
    await client.database.markInboundGroupSessionsAsNeedingUpload();
  }

  String get deviceId => client.deviceID ?? '';
  Iterable<mx.DeviceKeys> get otherDevices sync* {
    for (final device
        in client.userDeviceKeys[client.userID]?.deviceKeys.values ??
            const <mx.DeviceKeys>[]) {
      if (device.deviceId != null && device.deviceId != client.deviceID) {
        yield device;
      }
    }
  }

  /// Lists other devices in descending order of last activity.
  Future<List<mx.Device>> devices() async {
    final list = await client.getDevices() ?? [];
    return list.where((d) => d.deviceId != client.deviceID).toList()
      ..sort((a, b) => (b.lastSeenTs ?? 0).compareTo(a.lastSeenTs ?? 0));
  }

  /// Revokes another device through interactive authentication.
  ///
  /// Throws [ArgumentError] for an empty ID or the current device.
  Future<void> revoke(String id) {
    if (id == client.deviceID || id.isEmpty) throw ArgumentError.value(id);
    return client.uiaRequestBackground<void>(
      (auth) => client.deleteDevice(mx.DeviceId(id), auth: auth),
    );
  }

  Future<RecoveryState> status() =>
      client.getCryptoIdentityState().timeout(const Duration(seconds: 30));
  bool exists(RecoveryState state) =>
      state.keyBackupEnabled ||
      state.crossSigningEnabled ||
      client.encryption?.ssss.defaultKeyId != null;

  /// Checks [secret] against secret storage without running post-unlock
  /// recovery.
  Future<void> check(String secret) => client.encryption!.ssss.open().unlock(
    keyOrPassphrase: secret,
    postUnlock: false,
  );

  /// Unlocks the existing identity and downloads room keys if backup is
  /// enabled.
  Future<void> recover(String secret) async {
    final state = await status();
    if (state.initialized && !state.connected) {
      await client.restoreCryptoIdentity(secret);
    } else {
      await client.encryption!.ssss.open().unlock(keyOrPassphrase: secret);
    }
    if (state.keyBackupEnabled) {
      await client.encryption!.keyManager.loadAllKeys();
    }
  }

  /// Initializes recovery and returns the new recovery key.
  ///
  /// Throws [StateError] when recovery exists unless [reset] is explicit.
  /// Resetting replaces secret storage, key backup and cross-signing.
  Future<String> setup({required bool reset}) async {
    final state = await status();
    if (!reset && exists(state)) {
      throw StateError('Existing recovery requires explicit reset');
    }
    if (state.connected && state.keyBackupEnabled) {
      await client.encryption!.keyManager.loadAllKeys();
    }
    return client.initCryptoIdentity(
      wipeSecureStorage: reset,
      wipeKeyBackup: reset,
      wipeCrossSigning: reset,
    );
  }

  /// Handles interactive authentication for the duration of [action].
  ///
  /// Cancels unsupported stages and password challenges dismissed by [prompt].
  Future<T> authenticated<T>(
    Future<T> Function() action,
    Future<String?> Function() prompt,
  ) async {
    final subscription = client.onUiaRequest.stream.listen((request) async {
      if (request.state != mx.UiaRequestState.waitForUser) return;
      try {
        if (request.nextStages.contains(mx.AuthenticationTypes.dummy)) {
          await request.completeStage(
            mx.AuthenticationData(
              type: mx.AuthenticationTypes.dummy,
              session: request.session,
            ),
          );
        } else if (request.nextStages.contains(
          mx.AuthenticationTypes.password,
        )) {
          final value = await prompt();
          if (value == null || value.isEmpty) return request.cancel();
          await request.completeStage(
            mx.AuthenticationPassword(
              session: request.session,
              password: value,
              identifier: mx.AuthenticationUserIdentifier(user: client.userID!),
            ),
          );
        } else {
          request.cancel();
        }
      } catch (_) {
        request.cancel();
      }
    });
    try {
      return await action();
    } finally {
      await subscription.cancel();
    }
  }
}
