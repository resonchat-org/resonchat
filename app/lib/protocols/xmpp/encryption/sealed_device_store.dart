// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:synchronized/synchronized.dart';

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

  final _operations = Lock();
  // Concurrent stores for one account must agree on the first wrapping key.
  // Never wait for a database transaction while holding this lock.
  static final _creation = Lock();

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
    return _creation.synchronized(() async {
      final concurrent = await _readKey();
      if (concurrent != null) return concurrent;
      final fresh = await _cipher.newSecretKey();
      try {
        final encoded = base64Encode(await fresh.extractBytes());
        await _secure.write(key: sealingKeyName, value: encoded);
        if (await _secure.read(key: sealingKeyName) != encoded) {
          throw StateError('Device key write failed');
        }
        return fresh;
      } catch (_) {
        fresh.destroy();
        rethrow;
      }
    });
  }

  Future<void> saveSnapshot(Map<String, dynamic> json) =>
      savePrepared(() => json);

  Future<R> _run<R>(Future<R> Function(int) action) async {
    final session = Vault.instance.session;
    return _operations.synchronized(() async {
      Vault.instance.checkSession(session);
      final result = await action(session);
      Vault.instance.checkSession(session);
      return result;
    });
  }

  Future<void> savePrepared(
    FutureOr<Map<String, dynamic>> Function() prepare,
  ) => _run((session) async {
    final bytes = utf8.encode(jsonEncode(await prepare()));
    Vault.instance.checkSession(session);
    final key = await _keyForWrite();
    try {
      final sealed = await _cipher.encrypt(bytes, secretKey: key);
      Vault.instance.checkSession(session);
      await _write(sealed.concatenation());
    } finally {
      key.destroy();
    }
  });

  Future<void> clear() => _run((_) => _delete());

  Future<T?> load() => _restore(restoreSnapshot);
  Future<Map<String, dynamic>?> migrationSnapshot() => _restore((json) => json);

  // Only a missing record means no device. A failed read must never cause
  // automatic identity replacement or deletion of a recoverable snapshot.
  Future<R?> _restore<R>(FutureOr<R> Function(Map<String, dynamic>) decode) =>
      _run((_) async {
        final packed = await _read();
        if (packed == null) return null;
        final key = await _readKey();
        if (key == null) throw StateError('Missing sealing key');
        try {
          return await decode(await _unseal(packed, key));
        } finally {
          key.destroy();
        }
      });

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
