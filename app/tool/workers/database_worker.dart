// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:js_interop';

// The application and worker are built together against the same Drift lockfile.
// ignore: experimental_member_use
import 'package:drift/remote.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/persistence/connection/database_channel_web.dart';
import 'package:resonchat/persistence/connection/database_worker_web.dart';

@JS('self')
external web.DedicatedWorkerGlobalScope get scope;

void main() {
  scope.onmessage = ((web.MessageEvent event) async {
    scope.onmessage = null;
    final args = event.data as JSArray<JSAny?>;
    final key = (args[1] as JSArrayBuffer).toDart.asUint8List();
    try {
      final db = await openEncryptedDatabase(
        (args[0] as JSString).toDart,
        key,
        (args[2] as JSString?)?.toDart,
        preferIndexedDb: (args[4] as JSBoolean).toDart,
      );
      final server = DriftServer(db.executor, allowRemoteShutdown: true);
      unawaited(server.serve(databaseChannel(args[3] as web.MessagePort)));
      scope.postMessage(db.backend.toJS);
    } catch (_) {
      scope.postMessage(null);
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }).toJS;
}
