// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:js_interop';

import 'package:drift/drift.dart';

// The application and worker are built together against the same Drift lockfile.
// ignore: experimental_member_use
import 'package:drift/remote.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/persistence/connection/database_session.dart';
import 'package:resonchat/persistence/connection/database_channel_web.dart';
import 'package:resonchat/platform/browser_worker.dart';
import 'package:resonchat/security/envelope_store_web.dart';
import 'package:resonchat/security/vault.dart';

Future<QueryExecutor> openEncryptedStore(
  String name, {
  bool preferIndexedDb = false,
}) => openDatabaseSession(name, () => _openWorker(name, preferIndexedDb));

Future<QueryExecutor> _openWorker(String name, bool preferIndexedDb) async {
  final keys = BrowserKeys();
  final backend = await keys.databaseBackend(name);
  final key = await Vault.instance.withKey(
    'database/$name.sqlite3',
    (secret) async =>
        Uint8List.fromList(await secret.extractBytes()).buffer.toJS,
  );
  final worker = web.Worker('database_worker.js'.toJS);
  final ports = web.MessageChannel();
  try {
    final reply = await startWorker(
      worker,
      <JSAny?>[
        name.toJS,
        key,
        backend?.toJS,
        ports.port2,
        preferIndexedDb.toJS,
      ].toJS,
      transfer: <JSObject>[key, ports.port2].toJS,
    ) as JSString?;
    if (reply == null) throw StateError('Cannot open encrypted database');
    if (backend == null) await keys.rememberBackend(name, reply.toDart);
    final channel = databaseChannel(ports.port1);
    worker.onerror = worker.onmessageerror = ((web.Event e) {
      channel.sink.close();
    }).toJS;
    final db = await connectToRemoteAndInitialize(
      channel,
      singleClientMode: true,
    ).timeout(const Duration(seconds: 10));
    return db.executor.interceptWith(_WorkerLifetime(worker), sticky: false);
  } catch (_) {
    worker.terminate();
    ports.port1.close();
    rethrow;
  }
}

class _WorkerLifetime extends QueryInterceptor {
  _WorkerLifetime(this.worker);
  final web.Worker worker;
  @override
  Future<void> close(QueryExecutor inner) async {
    try {
      await inner.close().timeout(const Duration(seconds: 10));
    } finally {
      worker.terminate();
    }
  }
}
