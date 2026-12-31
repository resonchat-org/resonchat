// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:synchronized/synchronized.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/security/vault.dart';

/// Shared storage envelope for OMEMO devices. Each track supplies its own
/// database entry, per-account key purpose and snapshot codec.
abstract class SealedDeviceStore<T> {
  SealedDeviceStore({
    required this.accountId,
    required Future<List<int>?> Function() loadSecret,
    required Future<void> Function(List<int>) saveSecret,
    required Future<void> Function() deleteSecret,
  }) : _read = loadSecret,
       _write = saveSecret,
       _delete = deleteSecret;

  SealedDeviceStore.database(String accountId, AccountDatabase db, String entry)
    : this(
        accountId: accountId,
        loadSecret: () async {
          final value = await db.metadataDao.metaValue(entry);
          return value == null ? null : base64Decode(value);
        },
        saveSecret: (bytes) =>
            db.metadataDao.setMetaValue(entry, base64Encode(bytes)),
        deleteSecret: () => db.metadataDao.deleteMetaValue(entry),
      );

  final String accountId;
  final Future<List<int>?> Function() _read;
  final Future<void> Function(List<int>) _write;
  final Future<void> Function() _delete;

  String get sealingPurpose;
  FutureOr<T> restoreSnapshot(Map<String, dynamic> json);

  final _operations = Lock();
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
    final sealed = await Vault.instance.seal(sealingPurpose, bytes);
    Vault.instance.checkSession(session);
    await _write(sealed);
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
        final bytes = await Vault.instance.open(sealingPurpose, packed);
        return decode(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
      });
}
