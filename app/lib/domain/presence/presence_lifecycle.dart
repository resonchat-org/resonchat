// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// "Away when screen off / in background" (monocles presence preference).
// Remembers each account's show before backgrounding so resuming restores it,
// even if only some sessions were connected.

import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

class PresenceLifecycle {
  final Map<String, PresenceShow> _saved = {};

  bool get isAway => _saved.isNotEmpty;

  /// Records [current] for accounts not already backgrounded and returns the
  /// ids that should be switched to away now.
  Set<String> enterBackground(Map<String, PresenceShow> current) {
    final changed = <String>{};
    for (final entry in current.entries) {
      if (_saved.containsKey(entry.key)) continue;
      _saved[entry.key] = entry.value;
      changed.add(entry.key);
    }
    return changed;
  }

  /// Clears the saved state and returns the shows to restore per account.
  Map<String, PresenceShow> enterForeground() {
    if (_saved.isEmpty) return const {};
    final restore = Map<String, PresenceShow>.of(_saved);
    _saved.clear();
    return restore;
  }
}
