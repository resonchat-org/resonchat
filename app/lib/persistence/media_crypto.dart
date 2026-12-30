// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'package:resonchat/security/vault.dart';

/// Stop a paused stream even if the user has unlocked again in the meantime.
Stream<Uint8List> mediaBlocks(
  int session,
  Future<SecretKey> Function() derive,
  Stream<Uint8List> Function(SecretKey key) process,
) async* {
  final vault = Vault.instance;
  vault.checkSession(session);
  final key = await derive();
  try {
    vault.checkSession(session);
    await for (final block in process(key)) {
      vault.checkSession(session);
      yield block;
    }
  } finally {
    key.destroy();
  }
}

Future<Uint8List?> collectMedia(Stream<Uint8List> input) async {
  final session = Vault.instance.session;
  final result = BytesBuilder(copy: false);
  try {
    await for (final block in input) {
      result.add(block);
    }
    Vault.instance.checkSession(session);
    return result.takeBytes();
  } on SecretBoxAuthenticationError {
    return null;
  } on FormatException {
    return null;
  }
}
