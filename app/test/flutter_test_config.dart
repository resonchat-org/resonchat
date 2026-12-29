// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:resonchat/security/vault.dart';

/// Tests enter below the native startup gate. Give each suite its own key
/// without touching the host keystore or running the production KDF.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  FlutterSecureStorage.setMockInitialValues({});
  Vault.instance = Vault(
    _MemoryStore(),
    derivePassword: (pin, salt) async =>
        SecretKey((await Sha256().hash([...salt, ...utf8.encode(pin)])).bytes),
  );
  await Vault.instance.initialize();
  await testMain();
}

class _MemoryStore implements EnvelopeStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> replace(String? expected, String next) async {
    if (value != expected) throw StateError('Conflict');
    value = next;
  }
}
