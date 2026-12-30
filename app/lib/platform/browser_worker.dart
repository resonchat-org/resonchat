// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Wait for the worker's first reply. Never propagate worker data into errors.
Future<JSAny?> startWorker(
  web.Worker worker,
  JSAny message, {
  JSArray<JSObject>? transfer,
}) async {
  final ready = Completer<JSAny?>();
  worker.onmessage = ((web.MessageEvent event) {
    if (!ready.isCompleted) ready.complete(event.data);
  }).toJS;
  worker.onerror = worker.onmessageerror = ((web.Event event) {
    if (!ready.isCompleted) {
      ready.completeError(StateError('Worker unavailable'));
    }
  }).toJS;
  if (transfer == null) {
    worker.postMessage(message);
  } else {
    worker.postMessage(message, transfer);
  }
  try {
    return await ready.future.timeout(const Duration(seconds: 60));
  } finally {
    worker.onmessage = null;
    worker.onerror = worker.onmessageerror = null;
  }
}
