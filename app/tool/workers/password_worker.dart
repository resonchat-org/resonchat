// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'package:resonchat/security/password_derivation.dart';

@JS('self')
external web.DedicatedWorkerGlobalScope get scope;

void main() {
  scope.onmessage = ((web.MessageEvent event) async {
    try {
      final args = event.data as JSArray<JSAny>;
      final key = await deriveLockPassword((
        (args[0] as JSString).toDart,
        (args[1] as JSUint8Array).toDart,
      ));
      try {
        scope.postMessage(Uint8List.fromList(await key.extractBytes()).toJS);
      } finally {
        key.destroy();
      }
    } catch (_) {
      scope.postMessage(null);
    }
  }).toJS;
}
