// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:omemo_pq/omemo_pq.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/encryption/sealed_device_store.dart';

/// Device state plus session records, as sealed together.
class Omemo2SealedState {
  Omemo2SealedState(this.device, [Map<(String, int), Uint8List>? sessions])
    : sessions = sessions ?? {};

  final Omemo2DeviceState device;
  final Map<(String, int), Uint8List> sessions;
}

class Omemo2DeviceStore extends SealedDeviceStore<Omemo2SealedState> {
  Omemo2DeviceStore({
    required super.accountId,
    required super.loadSecret,
    required super.saveSecret,
    required super.deleteSecret,
    super.secureStorage,
  });

  Omemo2DeviceStore.database(String accountId, AppDatabase db)
    : super.database(accountId, db, 'omemo2_device_blob');

  @override
  String get sealingKeyName => 'resonchat.omemo2.device.sealing-key.$accountId';

  Future<void> save(Omemo2SealedState state) => saveSnapshot({
    'device': state.device.toJson(),
    'sessions': [
      for (final e in state.sessions.entries)
        {'jid': e.key.$1, 'rid': e.key.$2, 'record': base64Encode(e.value)},
    ],
  });

  @override
  Omemo2SealedState restoreSnapshot(Map<String, dynamic> map) {
    final device = Omemo2DeviceState.fromJson(
      map['device'] as Map<String, dynamic>,
    );
    final sessions = <(String, int), Uint8List>{};
    for (final s in map['sessions'] as List<dynamic>) {
      final m = s as Map<String, dynamic>;
      sessions[(m['jid'] as String, m['rid'] as int)] = base64Decode(
        m['record'] as String,
      );
    }
    return Omemo2SealedState(device, sessions);
  }
}
