// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartArgon2id;

Future<SecretKey> deriveLockPassword((String, List<int>) input) async {
  final password = SecretKeyData(
    utf8.encode(input.$1),
    overwriteWhenDestroyed: true,
  );
  try {
    // Runs in an isolate or a dedicated browser worker. Keep all four lanes in
    // that isolate so the KDF never waits on nested worker isolates.
    return await const DartArgon2id(
      maxIsolates: 0,
      memory: 65536,
      iterations: 3,
      parallelism: 4,
      hashLength: 32,
    ).deriveKey(secretKey: password, nonce: input.$2);
  } finally {
    password.destroy();
  }
}
