// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:resonchat/domain/calls/calls.dart';

/// One recovery window per outage. The session deadline bounds the entire
/// window, including time spent waiting for the signalling connection.
class IceRecovery {
  IceRecovery(this.call, {required this.online, required this.restart});
  final CallSession call;
  final bool Function() online;
  final Future<void> Function(bool Function() current) restart;
  Timer? _timer;
  int _epoch = 0;
  int _attempts = 0;

  void disconnected() {
    if (!call.live ||
        call.connectedAt == null ||
        call.state == CallState.reconnecting) {
      return;
    }
    call.update(CallState.reconnecting);
    // Give the initiator the first opportunity to restart.
    _schedule(Duration(seconds: call.incoming ? 9 : 3));
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    final epoch = ++_epoch;
    bool current() =>
        epoch == _epoch && call.live && call.state == CallState.reconnecting;
    if (!current() || _attempts >= 2) return;
    _timer = Timer(delay, () {
      if (!current()) return;
      if (!online()) {
        _schedule(const Duration(seconds: 2));
        return;
      }
      _attempts++;
      unawaited(
        call.guarded(() async {
          try {
            await restart(current);
          } catch (_) {
            // A late failure belongs to the outage that started this offer.
            if (current()) rethrow;
          }
          if (current()) negotiated();
        }),
      );
    });
  }

  // An answer only completes negotiation. It does not prove that media flows.
  void negotiated() => _schedule(const Duration(seconds: 18));

  void connected() {
    if (!call.live) return;
    cancel();
    call.update(CallState.connected);
  }

  void cancel() {
    _epoch++;
    _timer?.cancel();
    _attempts = 0;
  }
}
