// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/encryption/utils/crypto_setup_extension.dart';
import 'package:matrix/matrix.dart' as mx;

typedef RecoveryState = ({
  bool connected,
  bool initialized,
  bool keyBackupEnabled,
  bool crossSigningEnabled,
});

class MatrixAccountSecurity {
  MatrixAccountSecurity(this.client);
  final mx.Client client;

  Future<List<mx.Device>> devices() async {
    final list = await client.getDevices() ?? [];
    return list.where((d) => d.deviceId != client.deviceID).toList()
      ..sort((a, b) => (b.lastSeenTs ?? 0).compareTo(a.lastSeenTs ?? 0));
  }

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
  Future<void> check(String secret) => client.encryption!.ssss.open().unlock(
    keyOrPassphrase: secret,
    postUnlock: false,
  );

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
