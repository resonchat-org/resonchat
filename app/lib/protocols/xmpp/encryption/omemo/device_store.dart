// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:omemo_dart/omemo_dart.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/sealed_device_store.dart';

class OmemoDeviceStore extends SealedDeviceStore<AxolotlDevice> {
  OmemoDeviceStore({
    required super.accountId,
    required super.loadSecret,
    required super.saveSecret,
    required super.deleteSecret,
  });

  OmemoDeviceStore.database(String accountId, AccountDatabase db)
    : super.database(accountId, db, 'omemo_device_blob');

  @override
  String get sealingPurpose => 'omemo/classic/$accountId';

  Future<int> save(AxolotlDevice device) async {
    await savePrepared(() async {
      final ids = device.store.preKeyStore.store.keys.toList();
      return (await device.snapshot(ids)).toJson();
    });
    return device.deviceId;
  }

  @override
  Future<AxolotlDevice> restoreSnapshot(Map<String, dynamic> json) =>
      AxolotlDevice.fromSnapshot(AxolotlDeviceSnapshot.fromJson(json));
}
