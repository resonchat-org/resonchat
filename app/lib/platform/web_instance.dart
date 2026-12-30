// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool _ownsLock = false;

/// Hold until the document is destroyed, including while the UI is locked.
/// A second tab must not unlock an independent session against the same data.
Future<bool> acquireInstance() async {
  if (_ownsLock) return true;
  final ready = Completer<bool>();
  final held = Completer<JSAny?>();
  final request = web.window.navigator.locks.request(
    'resonchat-runtime',
    web.LockOptions(ifAvailable: true),
    ((web.Lock? lock) {
      _ownsLock = lock != null;
      if (_ownsLock) {
        // Re-enter through the startup gate after a back/forward cache restore.
        web.window.addEventListener(
          'pageshow',
          ((web.PageTransitionEvent event) {
            if (event.persisted) web.window.location.reload();
          }).toJS,
        );
      }
      ready.complete(_ownsLock);
      if (!_ownsLock) held.complete(null);
      return held.future.toJS;
    }).toJS,
  );
  unawaited(
    request.toDart.then<void>(
      (_) {},
      onError: (Object error) {
        if (!ready.isCompleted) {
          ready.completeError(StateError('Browser storage lock unavailable'));
        }
      },
    ),
  );
  return ready.future;
}
