// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

enum TypingState { inactive, composing, paused }

/// One timer per active conversation, shared by the inbox and open chat.
/// Protocol adapters supply canonical keys (Matrix room IDs are case-sensitive).
class TypingTracker {
  TypingTracker(this.staleAfter);

  final Duration staleAfter;
  final _active = <String, ({TypingState state, Timer timer})>{};
  final _changes = StreamController<(String, TypingState)>.broadcast();

  Stream<TypingState> watch(String id) => Stream<TypingState>.multi((out) {
    final sub = _changes.stream.listen((event) {
      if (event.$1 == id) out.add(event.$2);
    }, onDone: out.close);
    out.onCancel = sub.cancel;
    out.add(_active[id]?.state ?? TypingState.inactive);
  });

  void apply(String id, TypingState state) {
    if (_changes.isClosed) return;
    final old = _active.remove(id);
    old?.timer.cancel();
    if (state != TypingState.inactive) {
      _active[id] = (
        state: state,
        timer: Timer(staleAfter, () => apply(id, TypingState.inactive)),
      );
    }
    if ((old?.state ?? TypingState.inactive) != state) {
      _changes.add((id, state));
    }
  }

  void clear() {
    for (final id in _active.keys.toList()) {
      apply(id, TypingState.inactive);
    }
  }

  Future<void> close() {
    clear();
    return _changes.close();
  }
}

/// One editing burst per composer. Quick sends and paste-and-send need no
/// typing traffic. Only protocols with a typing lease require renewal.
class ComposerTyping {
  ComposerTyping(this._publish, this._refreshInterval);

  final Future<void> Function(TypingState) _publish;
  final Duration? Function() _refreshInterval;
  Timer? _start, _idle, _renew;
  bool _announced = false;

  void input() {
    _idle?.cancel();
    _idle = Timer(
      const Duration(seconds: 8),
      () => unawaited(stop(paused: true)),
    );
    if (_announced || _start != null) return;
    _start = Timer(const Duration(milliseconds: 350), () {
      _start = null;
      _announced = true;
      unawaited(_publish(TypingState.composing));
      if (_refreshInterval() case final interval?) {
        _renew = Timer.periodic(interval, (_) {
          unawaited(_publish(TypingState.composing));
        });
      }
    });
  }

  Future<void> stop({bool paused = false}) async {
    final announced = _announced;
    cancel();
    if (announced) {
      await _publish(paused ? TypingState.paused : TypingState.inactive);
    }
  }

  void cancel() {
    _start?.cancel();
    _start = null;
    _idle?.cancel();
    _renew?.cancel();
    _announced = false;
  }
}
