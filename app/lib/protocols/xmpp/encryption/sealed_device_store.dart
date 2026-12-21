// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:resonchat/persistence/database.dart';

/// Shared storage envelope for OMEMO devices. Each track supplies its own
/// database entry, per-account keystore key and snapshot codec.
abstract class SealedDeviceStore<T> {
  SealedDeviceStore({
    required this.accountId,
    required Future<List<int>?> Function() loadSecret,
    required Future<void> Function(List<int>) saveSecret,
    required Future<void> Function() deleteSecret,
    FlutterSecureStorage secureStorage = const FlutterSecureStorage(),
  }) : _read = loadSecret,
       _write = saveSecret,
       _delete = deleteSecret,
       _secure = secureStorage;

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
  final FlutterSecureStorage _secure;
  final _cipher = AesGcm.with256bits();

  String get sealingKeyName;
  FutureOr<T> restoreSnapshot(Map<String, dynamic> json);

  Future<SecretKey> _sealingKey() async {
    final existing = await _secure.read(key: sealingKeyName);
    if (existing != null) return SecretKey(base64Decode(existing));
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
      secretKey: await _sealingKey(),
    );
    await _write(sealed.concatenation());
  }

  Future<void> clear() => _delete();

  Future<T?> load() async {
    final packed = await _read();
    if (packed == null ||
        packed.length <= _cipher.nonceLength + _cipher.macAlgorithm.macLength) {
      return null;
    }
    // A keystore outage does not imply a corrupt snapshot.
    final key = await _sealingKey();
    try {
      return await restoreSnapshot(await _unseal(packed, key));
    } catch (_) {
      await clear();
      return null;
    }
  }

  // Migration must fail on a missing sealing key or damaged device. Never
  // generate a replacement key or delete the original on an export failure.
  Future<Map<String, dynamic>?> migrationSnapshot() async {
    final packed = await _read();
    if (packed == null) return null;
    final key = await _secure.read(key: sealingKeyName);
    if (key == null) throw StateError('Missing sealing key');
    return _unseal(packed, SecretKey(base64Decode(key)));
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
