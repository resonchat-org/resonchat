// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:omemo_dart/omemo_dart.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/encryption/sealed_device_store.dart';

class OmemoDeviceStore extends SealedDeviceStore<AxolotlDevice> {
  OmemoDeviceStore({
    required super.accountId,
    required super.loadSecret,
    required super.saveSecret,
    required super.deleteSecret,
    super.secureStorage,
  });

  OmemoDeviceStore.database(String accountId, AppDatabase db)
    : super.database(accountId, db, 'omemo_device_blob');

  @override
  String get sealingKeyName => 'resonchat.device.sealing-key.$accountId';

  // Classic OMEMO regenerates an unreadable device after a reinstall.
  @override
  bool get discardInvalidDevice => true;

  Future<int> save(AxolotlDevice device) async {
    final preKeyIds = device.store.preKeyStore.store.keys.toList();
    final snap = await device.snapshot(preKeyIds);
    await saveSnapshot(snap.toJson());
    return device.deviceId;
  }

  @override
  Future<AxolotlDevice> restoreSnapshot(Map<String, dynamic> json) =>
      AxolotlDevice.fromSnapshot(AxolotlDeviceSnapshot.fromJson(json));
}
