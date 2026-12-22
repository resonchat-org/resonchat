// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_core/theme/text_scale.dart';

void main() {
  test('text scale accepts only known choices and defaults to 1.0', () {
    expect(textScaleFromStored('0.85'), 0.85);
    expect(textScaleFromStored('1'), 1.0);
    expect(textScaleFromStored('1.15'), 1.15);
    expect(textScaleFromStored('1.3'), 1.3);
    expect(textScaleFromStored('2.0'), 1.0);
    expect(textScaleFromStored('bogus'), 1.0);
    expect(textScaleFromStored(null), 1.0);
  });
}
