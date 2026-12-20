// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';

final matrixSettingsProvider = AsyncNotifierProvider.autoDispose
    .family<MatrixSettingsViewModel, String?, MatrixSession>(
      MatrixSettingsViewModel.new,
    );

class MatrixSettingsViewModel
    extends AutoDisposeFamilyAsyncNotifier<String?, MatrixSession> {
  bool _disposed = false;
  @override
  Future<String?> build(MatrixSession arg) async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (deviceId.isEmpty) return null;
    final device = await arg.client.getDevice(mx.DeviceId(deviceId));
    return device.displayName;
  }

  String? get homeserver => arg.client.homeserver?.toString();

  Future<void> rename(String name) async {
    if (name.isEmpty || name == state.valueOrNull) return;
    await arg.client.updateDevice(mx.DeviceId(deviceId), displayName: name);
    if (!_disposed) state = AsyncData(name);
  }

  Future<void> recover(String secret) async {
    final encryption = arg.client.encryption!;
    await encryption.ssss.open().unlock(keyOrPassphrase: secret);
    await encryption.keyManager.loadAllKeys();
    arg.refresh();
  }

  String get deviceId => arg.client.deviceID ?? '';
  Iterable<mx.DeviceKeys> get otherDevices sync* {
    final client = arg.client;
    for (final device
        in client.userDeviceKeys[client.userID]?.deviceKeys.values ??
            const <mx.DeviceKeys>[]) {
      if (device.deviceId != null && device.deviceId != client.deviceID) {
        yield device;
      }
    }
  }

  Future<KeyVerification> verify(mx.DeviceKeys device) async {
    final request = await device.startVerification();
    arg.trackVerification(request);
    return request;
  }
}
