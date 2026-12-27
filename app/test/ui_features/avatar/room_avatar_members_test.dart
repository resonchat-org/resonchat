// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_features/avatar/room_avatar_members.dart';

void main() {
  test('sample is unique, room-specific and independent of roster order', () {
    final roster = List.generate(100, (n) => 'user$n@example.org');
    List<String> sample(String room, Iterable<String> ids) =>
        roomAvatarMembers(room, ids, (id) => id);
    final selected = sample('first', roster);
    expect(selected.toSet(), hasLength(4));
    expect(selected, sample('first', ['', ...roster.reversed, ...roster]));
    expect(selected, isNot(sample('second', roster)));
    expect(sample('first', ['', 'one', 'one']), ['one']);
    final afterLeave = sample('first', roster.where((id) => id != selected[1]));
    expect(afterLeave.take(3), [selected[0], selected[2], selected[3]]);
    expect(selected, isNot(contains(afterLeave.last)));
  });
}
