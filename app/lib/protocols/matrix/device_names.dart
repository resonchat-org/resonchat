// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/client_identity.dart';
import 'package:resonchat/persistence/account/account_database.dart';

/// Only replace names that this installation assigned. The device ID and
/// encryption keys are independent of the human-readable label.
class MatrixDeviceNames {
  MatrixDeviceNames(this.client, this.db);
  final mx.Client client;
  final AccountDatabase db;
  final identity = ClientIdentity();
  final _lock = Lock();
  bool _closed = false;

  Future<String> automaticName() async =>
      identity.deviceName(await ClientIdentity.suffix(db));

  Future<void> rename(mx.DeviceId id, String name) =>
      _lock.synchronized(() async {
        await client.updateDevice(id, displayName: name);
        await db.metadataDao.setMetaValue('device_name:$id', 'custom');
      });

  Future<void> sync() => _lock.synchronized(() async {
    final id = client.deviceID;
    if (_closed || id == null) return;
    final key = 'device_name:$id';
    final previous = await db.metadataDao.metaValue(key);
    if (previous == 'custom') return;
    final desired = await automaticName();
    if (_closed || previous == desired) return;
    final current = (await client.getDevice(id)).displayName;
    if (_closed || id != client.deviceID) return;
    if (current != desired) {
      // Older releases used the literal app name at login.
      if (current != (previous ?? 'ResonChat')) {
        await db.metadataDao.setMetaValue(key, 'custom');
        return;
      }
      await client.updateDevice(id, displayName: desired);
    }
    await db.metadataDao.setMetaValue(key, desired);
  });

  Future<void> close() {
    _closed = true;
    return _lock.synchronized(() {});
  }
}
