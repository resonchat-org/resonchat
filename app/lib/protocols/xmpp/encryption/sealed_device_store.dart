// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/security/vault.dart';

/// Shared storage envelope for OMEMO devices. Each track supplies its own
/// database entry, per-account keystore key and snapshot codec.
abstract class SealedDeviceStore<T> {
  SealedDeviceStore({
    required this.accountId,
    required Future<List<int>?> Function() loadSecret,
    required Future<void> Function(List<int>) saveSecret,
    required Future<void> Function() deleteSecret,
    FlutterSecureStorage secureStorage = platformKeyStore,
  }) : _read = loadSecret,
       _write = saveSecret,
       _delete = deleteSecret,
       _secure = ProtectedStorage(secureStorage);

  SealedDeviceStore.database(String accountId, AppDatabase db, String entry)
    : this(
        accountId: accountId,
        loadSecret: () async {
          final value = await db.metaValue(entry);
          return value == null ? null : base64Decode(value);
        },
        saveSecret: (bytes) => db.setMetaValue(entry, base64Encode(bytes)),
        deleteSecret: () => db.deleteMetaValue(entry),
      );

  final String accountId;
  final Future<List<int>?> Function() _read;
  final Future<void> Function(List<int>) _write;
  final Future<void> Function() _delete;
  final ProtectedStorage _secure;
  final _cipher = AesGcm.with256bits();

  String get sealingKeyName;
  FutureOr<T> restoreSnapshot(Map<String, dynamic> json);

  Future<SecretKey?> _readKey() async {
    final value = await _secure.read(key: sealingKeyName);
    return value == null ? null : SecretKey(base64Decode(value));
  }

  Future<SecretKey> _keyForWrite() async {
    final existing = await _readKey();
    if (existing != null) return existing;
    // Create a key only for the first write. A transient keystore miss
    // must never replace the key protecting a previous snapshot.
    if (await _read() != null) throw StateError('Missing sealing key');
    final fresh = await _cipher.newSecretKey();
    await _secure.write(
      key: sealingKeyName,
      value: base64Encode(await fresh.extractBytes()),
    );
    return fresh;
  }

  Future<void> saveSnapshot(Map<String, dynamic> json) async {
    final sealed = await _cipher.encrypt(
      utf8.encode(jsonEncode(json)),
      secretKey: await _keyForWrite(),
    );
    await _write(sealed.concatenation());
  }

  Future<void> clear() => _delete();

  bool get discardInvalidDevice => false;

  Future<T?> load() =>
      _restore(restoreSnapshot, discardInvalid: discardInvalidDevice);

  /// Migration reads must never discard a device or generate a new key.
  Future<Map<String, dynamic>?> migrationSnapshot() => _restore((json) => json);

  Future<R?> _restore<R>(
    FutureOr<R> Function(Map<String, dynamic>) decode, {
    bool discardInvalid = false,
  }) async {
    final packed = await _read();
    if (packed == null) return null;
    // Storage errors must propagate even when the caller permits resetting
    // an invalid device.
    final key = await _readKey();
    try {
      if (key == null) throw StateError('Missing sealing key');
      return await decode(await _unseal(packed, key));
    } catch (_) {
      if (!discardInvalid) rethrow;
      await clear();
      return null;
    }
  }

  Future<Map<String, dynamic>> _unseal(List<int> packed, SecretKey key) async {
    final bytes = await _cipher.decrypt(
      SecretBox.fromConcatenation(
        packed,
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      ),
      secretKey: key,
    );
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }
}
