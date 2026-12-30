// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/platform/browser_worker.dart';
import 'package:resonchat/security/vault.dart';

/// The envelope must be readable before either encrypted database opens.
class BrowserKeys implements EnvelopeStore, DeviceKeys {
  BrowserKeys({this.name = 'resonchat-keys'});
  final String name;
  static const _store = 'keys';
  String get _marker => '$name.initialized';
  Future<web.IDBDatabase> _open() {
    final result = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(name, 1);
    request.onupgradeneeded = ((web.Event e) {
      (request.result as web.IDBDatabase).createObjectStore(_store);
    }).toJS;
    request.onsuccess = ((web.Event e) => result.complete(
      request.result as web.IDBDatabase,
    )).toJS;
    request.onerror = ((web.Event e) => result.completeError(
      StateError('Cannot open key store'),
    )).toJS;
    return result.future;
  }

  Future<JSAny?> _run(
    web.IDBRequest Function(web.IDBObjectStore) action, {
    bool write = false,
  }) async {
    final db = await _open();
    try {
      final done = Completer<JSAny?>();
      final tx = write
          ? db.transaction(
              _store.toJS,
              'readwrite',
              web.IDBTransactionOptions(durability: 'strict'),
            )
          : db.transaction(_store.toJS, 'readonly');
      final req = action(tx.objectStore(_store));
      tx.oncomplete = ((web.Event e) => done.complete(req.result)).toJS;
      tx.onabort = ((web.Event e) => done.completeError(
        StateError('Key transaction failed'),
      )).toJS;
      return await done.future;
    } finally {
      db.close();
    }
  }

  // Remember the chosen backend even when browser capabilities change.
  Future<String?> databaseBackend(String name) async {
    final value =
        (await _run((s) => s.get('db/$name'.toJS)) as JSString?)?.toDart;
    if (value != null && value != 'idb' && value != 'opfs') {
      throw StateError('Unknown database backend');
    }
    return value;
  }

  Future<void> rememberBackend(String name, String backend) async {
    await _run((s) => s.add(backend.toJS, 'db/$name'.toJS), write: true);
  }

  @override
  Future<String?> read() async {
    final raw = await _run((s) => s.get('envelope'.toJS)) as JSString?;
    // A separate presence flag also detects deletion of the whole key DB
    // while origin-private files or credentials are still present.
    if (raw == null &&
        (web.window.localStorage.getItem(_marker) != null ||
            (await _run((s) => s.get('initialized'.toJS))) != null)) {
      throw StateError('Missing key envelope');
    }
    if (raw != null && web.window.localStorage.getItem(_marker) == null) {
      web.window.localStorage.setItem(_marker, '1');
    }
    return raw?.toDart;
  }

  @override
  Future<void> replace(String? expected, String value) async {
    await _run((s) {
      final req = s.get('envelope'.toJS);
      req.onsuccess = ((web.Event e) {
        if ((req.result as JSString?)?.toDart != expected) {
          s.transaction.abort();
          return;
        }
        s.put(value.toJS, 'envelope'.toJS);
        s.put(true.toJS, 'initialized'.toJS);
      }).toJS;
      return req;
    }, write: true);
  }

  @override
  Future<SecretKey> create(String id) async {
    final seed = Uint8List(32).toJS;
    final crypto = web.window.crypto;
    crypto.getRandomValues(seed);
    try {
      final key = await crypto.subtle
          .importKey('raw', seed, 'HKDF'.toJS, false, ['deriveBits'.toJS].toJS)
          .toDart;
      await _run((s) => s.add(key, id.toJS), write: true);
      return await load(id);
    } finally {
      seed.toDart.fillRange(0, 32, 0);
    }
  }

  @override
  Future<SecretKey> load(String id) async {
    final key = await _run((s) => s.get(id.toJS)) as web.CryptoKey?;
    if (key == null || key.extractable) {
      throw StateError('Device key unavailable');
    }
    final params = {
      'name': 'HKDF',
      'hash': 'SHA-256',
      'salt': utf8.encode(id).toJS,
      'info': utf8.encode('resonchat.device.v1').toJS,
    }.jsify()!;
    final bits = await web.window.crypto.subtle
        .deriveBits(params, key, 256)
        .toDart;
    return SecretKeyData(
      bits.toDart.asUint8List(),
      overwriteWhenDestroyed: true,
    );
  }

  @override
  Future<void> delete(String id) async {
    await _run((s) => s.delete(id.toJS), write: true);
    if (await _run((s) => s.get(id.toJS)) != null) {
      throw StateError('Device key deletion failed');
    }
  }
}

Future<SecretKey> deriveWebPassword(String input, List<int> salt) async {
  final worker = web.Worker('password_worker.js'.toJS);
  try {
    final bytes = await startWorker(
      worker,
      <JSAny>[input.toJS, Uint8List.fromList(salt).toJS].toJS,
    ) as JSUint8Array?;
    if (bytes == null || bytes.toDart.length != 32) {
      throw StateError('Password derivation failed');
    }
    return SecretKeyData(bytes.toDart, overwriteWhenDestroyed: true);
  } finally {
    worker.terminate();
  }
}

void installVault() {
  final keys = BrowserKeys();
  Vault.instance = Vault(keys, device: keys, derivePassword: deriveWebPassword);
}
