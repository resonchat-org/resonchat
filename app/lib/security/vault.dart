// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart' show DartArgon2id;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/security/lock_method.dart';

// Never let a transient Android keystore failure erase the only device key.
const platformKeyStore = FlutterSecureStorage(
  aOptions: AndroidOptions(resetOnError: false),
);

abstract interface class EnvelopeStore {
  Future<String?> read();
  Future<void> replace(String? expected, String value);
}

typedef PasswordDerivation = Future<SecretKey> Function(
  String input,
  List<int> salt,
);

Future<SecretKey> _derivePassword(String input, List<int> salt) =>
    compute(_argon, (input, salt));

Future<SecretKey> _argon((String, List<int>) input) async {
  final password = SecretKeyData(
    utf8.encode(input.$1),
    overwriteWhenDestroyed: true,
  );
  try {
    // compute already runs off the UI thread. Keep all four lanes in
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

final _cipher = AesGcm.with256bits();

SecretBox _box(String encoded) => SecretBox.fromConcatenation(
  base64Decode(encoded),
  nonceLength: 12,
  macLength: 16,
);

/// Version 1 fixes the KDF parameters. Never take work factors from disk.
class _Envelope {
  _Envelope(this.method, this.salt, this.sealed, this.retired);
  final LockMethod? method;
  final String salt;
  final String sealed;
  final String? retired;

  String get deviceId => 'resonchat.device.$salt';
  // Preserve version 1's authenticated device and board discriminators.
  static Object _tag(LockMethod? method) => switch (method) {
    null => false,
    LockMethod.pin => true,
    LockMethod.password => 'password',
  };
  String get encoded => jsonEncode([1, _tag(method), salt, sealed, retired]);
  static List<int> aad(LockMethod? method, String salt) =>
      utf8.encode(jsonEncode([1, _tag(method), salt]));

  factory _Envelope.parse(String value) {
    if (jsonDecode(value) case [
      1,
      final Object tag,
      final String salt,
      final String sealed,
      final String? retired,
    ]) {
      final method = switch (tag) {
        false => null,
        true => LockMethod.pin,
        'password' => LockMethod.password,
        _ => throw const FormatException('Unknown lock method'),
      };
      if (base64Decode(salt).length == 16 &&
          base64Decode(sealed).length == 60 &&
          (retired == null ||
              (method != null && base64Decode(retired).length == 16))) {
        return _Envelope(method, salt, sealed, retired);
      }
    }
    throw const FormatException('Invalid key envelope');
  }
}

class Vault {
  Vault(
    this.store, {
    this.device = platformKeyStore,
    this.derivePassword = _derivePassword,
  });
  static late final Vault instance;
  final EnvelopeStore store;
  final FlutterSecureStorage device;
  final PasswordDerivation derivePassword;
  final _mutex = Lock();
  _Envelope? _record;
  SecretKeyData? _master;

  LockMethod? get method => _record?.method;
  bool get protected => method != null;
  bool get unlocked => _master != null;

  Future<void> initialize() => _mutex.synchronized(() async {
    if (unlocked) return;
    final raw = await store.read();
    if (raw == null) {
      final master = SecretKeyData.random(length: 32);
      try {
        await _wrap(master, null, null);
        _master = master;
      } catch (_) {
        master.destroy();
        rethrow;
      }
      return;
    }
    _record = _Envelope.parse(raw);
    await _retireDevice();
    if (!protected) _master = await _open(null);
  });

  Future<SecretKeyData> _open(String? input) async {
    final record = _record!;
    final SecretKey key;
    if (record.method case final method?) {
      key = await derivePassword(
        method.input(input!),
        base64Decode(record.salt),
      );
    } else {
      final raw = await device.read(key: record.deviceId);
      if (raw == null) throw StateError('Device key unavailable');
      key = SecretKeyData(base64Decode(raw), overwriteWhenDestroyed: true);
    }
    try {
      return SecretKeyData(
        await _cipher.decrypt(
          _box(record.sealed),
          secretKey: key,
          aad: _Envelope.aad(record.method, record.salt),
        ),
        overwriteWhenDestroyed: true,
      );
    } finally {
      key.destroy();
    }
  }

  Future<bool> unlock(String input) => _mutex.synchronized(() async {
    if (!protected || unlocked) return false;
    try {
      final master = await _open(input);
      try {
        if (await store.read() != _record!.encoded) {
          throw StateError('Key envelope changed');
        }
      } catch (_) {
        master.destroy();
        rethrow;
      }
      _master = master;
      return true;
    } on SecretBoxAuthenticationError {
      return false;
    }
  });

  Future<void> lock() => _mutex.synchronized(() {
    _master?.destroy();
    _master = null;
  });

  Future<bool> change({String? current, String? next, LockMethod? method}) =>
      _mutex.synchronized(() async {
        final master = _master;
        if (master == null) throw StateError('Locked');
        if (method != null && next == null) return false;
        final target = next == null
            ? null
            : method ?? this.method ?? LockMethod.pin;
        if (next != null && !target!.accepts(next)) return false;
        await _retireDevice();
        if (protected) {
          if (current == null) return false;
          try {
            (await _open(current)).destroy();
          } on SecretBoxAuthenticationError {
            return false;
          }
        }
        await _wrap(master, target, next);
        await _retireDevice();
        return true;
      });

  Future<void> _wrap(
    SecretKeyData master,
    LockMethod? method,
    String? next,
  ) async {
    final salt = base64UrlEncode(SecretKeyData.random(length: 16).bytes);
    final key = method != null
        ? await derivePassword(method.input(next!), base64Decode(salt))
        : SecretKeyData.random(length: 32);
    try {
      final aad = _Envelope.aad(method, salt);
      final box = await _cipher.encrypt(master.bytes, secretKey: key, aad: aad);
      final old = _record;
      final record = _Envelope(
        method,
        salt,
        base64Encode(box.concatenation()),
        old != null && old.method == null ? old.salt : null,
      );
      if (method == null) {
        final value = base64Encode(await key.extractBytes());
        await device.write(key: record.deviceId, value: value);
        if (await device.read(key: record.deviceId) != value) {
          throw StateError('Device key write failed');
        }
      }
      final check = SecretKeyData(
        await _cipher.decrypt(_box(record.sealed), secretKey: key, aad: aad),
        overwriteWhenDestroyed: true,
      );
      try {
        if (check != master) throw StateError('Key verification failed');
      } finally {
        check.destroy();
      }
      await store.replace(old?.encoded, record.encoded);
      _record = record;
    } finally {
      key.destroy();
    }
  }

  // A crash after the atomic switch may leave the obsolete device key.
  // Finish deletion before reporting success or opening the next session.
  Future<void> _retireDevice() async {
    final record = _record;
    final retired = record?.retired;
    if (record == null || retired == null) return;
    final id = 'resonchat.device.$retired';
    await device.delete(key: id);
    if (await device.read(key: id) != null) {
      throw StateError('Device key deletion failed');
    }
    final clean = _Envelope(record.method, record.salt, record.sealed, null);
    await store.replace(record.encoded, clean.encoded);
    _record = clean;
  }

  Future<List<int>> seal(String purpose, List<int> value) async {
    final key = await derive(purpose);
    try {
      return (await _cipher.encrypt(value, secretKey: key)).concatenation();
    } finally {
      key.destroy();
    }
  }

  Future<List<int>> open(String purpose, List<int> value) async {
    final key = await derive(purpose);
    try {
      final box = SecretBox.fromConcatenation(
        value,
        nonceLength: 12,
        macLength: 16,
      );
      return await _cipher.decrypt(box, secretKey: key);
    } finally {
      key.destroy();
    }
  }

  Future<SecretKey> derive(String purpose) async {
    final master = _master;
    if (master == null) throw StateError('Locked');
    final key = await Hkdf(
      hmac: Hmac.sha256(),
      outputLength: 32,
    ).deriveKey(secretKey: master, info: utf8.encode('resonchat/v1/$purpose'));
    if (!identical(master, _master)) {
      key.destroy();
      throw StateError('Session closed');
    }
    return key;
  }
}

/// Web retains its platform storage. Full locking requires native SQLCipher.
class ProtectedStorage {
  const ProtectedStorage(this.storage);
  final FlutterSecureStorage storage;

  Future<String?> read({required String key}) async {
    final raw = await storage.read(key: key);
    if (kIsWeb || raw == null) return raw;
    return utf8.decode(
      await Vault.instance.open('storage/$key', base64Decode(raw)),
    );
  }

  Future<void> write({required String key, required String value}) async {
    if (kIsWeb) return storage.write(key: key, value: value);
    final sealed = await Vault.instance.seal(
      'storage/$key',
      utf8.encode(value),
    );
    await storage.write(key: key, value: base64Encode(sealed));
  }
}
