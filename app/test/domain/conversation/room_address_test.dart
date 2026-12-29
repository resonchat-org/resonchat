// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/conversation/room_address.dart';

void main() {
  test('room localparts use five to eight lowercase letters', () {
    final random = Random(1);
    final names = {
      for (var i = 0; i < 64; i++) pronounceableRoomLocalpart(random),
    };
    expect(names, everyElement(matches(RegExp(r'^[a-z]{5,8}$'))));
    expect(names.map((name) => name.length).toSet(), {5, 6, 7, 8});
  });
}
