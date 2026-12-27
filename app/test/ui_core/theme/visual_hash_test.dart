// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_core/theme/visual_hash.dart';

void main() {
  test('visual seeds preserve existing account colours and identicons', () {
    expect(visualHash('hello'), 0x4f9f2cab);
  });
}
