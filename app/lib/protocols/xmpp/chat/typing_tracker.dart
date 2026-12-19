// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Last XEP-0085 chat state per bare JID, used by the chat list to show
// "typing…" for conversations that are not currently open. Entries go stale
// after [staleAfter] so a dropped connection cannot leave the indicator on.

import 'package:resonchat/domain/messaging/typing.dart';

/// How long an unrefreshed composing/paused state stays visible.
const Duration kTypingStaleAfter = Duration(seconds: 12);

class TypingTracker {
  TypingTracker({this.staleAfter = kTypingStaleAfter});

  final Duration staleAfter;
  final Map<String, ({TypingState state, DateTime at})> _states = {};

  TypingState stateFor(String bareJid, {DateTime? now}) {
    final key = bareJid.toLowerCase();
    final entry = _states[key];
    if (entry == null) return TypingState.inactive;
    final at = now ?? DateTime.now();
    if (at.difference(entry.at) > staleAfter) {
      _states.remove(key);
      return TypingState.inactive;
    }
    return entry.state;
  }

  void apply(String bareJid, TypingState state, {DateTime? at}) {
    final key = bareJid.toLowerCase();
    if (state == TypingState.inactive) {
      _states.remove(key);
      return;
    }
    _states[key] = (state: state, at: at ?? DateTime.now());
  }

  void clear() => _states.clear();
}
