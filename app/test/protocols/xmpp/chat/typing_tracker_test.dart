// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/protocols/xmpp/chat/typing_tracker.dart';

void main() {
  test('tracks composing per bare JID, case-insensitively', () {
    final tracker = TypingTracker(staleAfter: const Duration(seconds: 12));
    final t0 = DateTime(2026, 1, 1, 12);
    tracker.apply('Bob@Example.org', TypingState.composing, at: t0);
    expect(
      tracker.stateFor(
        'bob@example.org',
        now: t0.add(const Duration(seconds: 5)),
      ),
      TypingState.composing,
    );
    tracker.apply('bob@example.org', TypingState.paused, at: t0);
    expect(
      tracker.stateFor(
        'bob@example.org',
        now: t0.add(const Duration(seconds: 1)),
      ),
      TypingState.paused,
    );
    tracker.apply('bob@example.org', TypingState.inactive, at: t0);
    expect(
      tracker.stateFor(
        'bob@example.org',
        now: t0.add(const Duration(seconds: 1)),
      ),
      TypingState.inactive,
    );
  });

  test('entries expire after the stale window and clear drops all', () {
    final tracker = TypingTracker(staleAfter: const Duration(seconds: 12));
    final t0 = DateTime(2026, 1, 1, 12);
    tracker.apply('a@example.org', TypingState.composing, at: t0);
    expect(
      tracker.stateFor(
        'a@example.org',
        now: t0.add(const Duration(seconds: 13)),
      ),
      TypingState.inactive,
    );
    tracker.apply('a@example.org', TypingState.composing, at: t0);
    tracker.clear();
    expect(tracker.stateFor('a@example.org', now: t0), TypingState.inactive);
  });
}
