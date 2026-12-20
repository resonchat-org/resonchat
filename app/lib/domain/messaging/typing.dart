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
