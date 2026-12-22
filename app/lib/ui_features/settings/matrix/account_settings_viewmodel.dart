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

class MatrixSettingsViewModel extends AsyncNotifier<String?> {
  MatrixSettingsViewModel(this.session);
  final MatrixSession session;

  @override
  Future<String?> build() async {
    if (deviceId.isEmpty) return null;
    final device = await session.client.getDevice(mx.DeviceId(deviceId));
    return device.displayName;
  }

  String? get homeserver => session.client.homeserver?.toString();

  Future<void> rename(String name) async {
    if (name.isEmpty || name == state.value) return;
    await session.client.updateDevice(mx.DeviceId(deviceId), displayName: name);
    if (ref.mounted) state = AsyncData(name);
  }

  String get deviceId => session.client.deviceID ?? '';
  Iterable<mx.DeviceKeys> get otherDevices sync* {
    final client = session.client;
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
    session.trackVerification(request);
    return request;
  }
}
