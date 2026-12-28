// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/matrix/permissions.dart';

void main() {
  test('power changes respect defaults, preserve other rules and reject escalation', () {
    const current = <String, Object?>{
      'events_default': 5,
      'state_default': 40,
      'events': {'m.room.name': 80},
      'users': {'@admin:example.org': 100},
      'org.example': true,
    };
    expect(requiredPower(current, 'm.room.message'), 5);
    expect(requiredPower(current, 'm.reaction'), 5);
    expect(requiredPower(current, 'm.room.pinned_events'), 40);
    expect(requiredPower(current, 'm.room.topic'), 40);
    expect(updatePower(current, 'm.room.topic', 20, 50), {
      ...current,
      'events': {'m.room.name': 80, 'm.room.topic': 20},
    });
    expect(updatePower(current, 'kick', 35, 50), {...current, 'kick': 35});
    expect(
      () => updatePower(current, 'm.room.name', 10, 50),
      throwsArgumentError,
    );
    expect(() => updatePower(current, 'invite', 80, 50), throwsArgumentError);
  });
}
