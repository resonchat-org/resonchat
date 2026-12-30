// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// For sequential replay and forwarding loops only. The first message goes
/// immediately and slow sends already count towards the minimum spacing.
class BatchPacer {
  static const _interval = Duration(milliseconds: 250);
  final _clock = Stopwatch();

  Future<void> beforeNext() async {
    if (_clock.isRunning) {
      final remaining = _interval - _clock.elapsed;
      if (remaining > Duration.zero) await Future<void>.delayed(remaining);
    }
    _clock
      ..reset()
      ..start();
  }
}
