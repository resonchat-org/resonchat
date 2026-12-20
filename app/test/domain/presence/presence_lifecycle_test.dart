// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/domain/presence/presence_lifecycle.dart';

void main() {
  test('background stores each account show once and restores it', () {
    final lifecycle = PresenceLifecycle();
    expect(lifecycle.isAway, isFalse);
    expect(lifecycle.enterBackground(const {}), isEmpty);

    final first = lifecycle.enterBackground(const {
      'a': PresenceShow.chat,
      'b': PresenceShow.dnd,
    });
    expect(first, {'a', 'b'});
    expect(lifecycle.isAway, isTrue);

    // A second background event must not overwrite the remembered shows.
    expect(
      lifecycle.enterBackground(const {
        'a': PresenceShow.away,
        'b': PresenceShow.away,
      }),
      isEmpty,
    );

    expect(lifecycle.enterForeground(), {
      'a': PresenceShow.chat,
      'b': PresenceShow.dnd,
    });
    expect(lifecycle.isAway, isFalse);
    expect(lifecycle.enterForeground(), isEmpty);
  });
}
