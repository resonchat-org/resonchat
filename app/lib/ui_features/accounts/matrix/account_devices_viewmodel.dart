// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';

final matrixAccountDevicesProvider = AsyncNotifierProvider.autoDispose
    .family<MatrixAccountDevicesViewModel, String?, MatrixSession>(
      MatrixAccountDevicesViewModel.new,
    );

class MatrixAccountDevicesViewModel extends AsyncNotifier<String?> {
  MatrixAccountDevicesViewModel(this.session);
  final MatrixSession session;

  @override
  Future<String?> build() => session.security.deviceName();

  Future<void> rename(String name) async {
    if (name.isEmpty || name == state.value) return;
    await session.deviceNames.rename(mx.DeviceId(deviceId), name);
    if (ref.mounted) state = AsyncData(name);
  }

  String get deviceId => session.security.deviceId;
  Iterable<mx.DeviceKeys> get otherDevices => session.security.otherDevices;

  Future<KeyVerification> verify(mx.DeviceKeys device) async {
    final request = await device.startVerification();
    session.trackVerification(request);
    return request;
  }
}
