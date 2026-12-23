// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_core/theme/text_scale.dart';

void main() {
  test('text scale accepts only known choices and defaults to 1.0', () {
    expect(AppTextSize.fromStored('0.85'), AppTextSize.small);
    expect(AppTextSize.fromStored('1'), AppTextSize.normal);
    expect(AppTextSize.fromStored('1.15'), AppTextSize.large);
    expect(AppTextSize.fromStored('1.3'), AppTextSize.extraLarge);
    expect(AppTextSize.fromStored('2.0'), AppTextSize.normal);
    expect(AppTextSize.fromStored('bogus'), AppTextSize.normal);
    expect(AppTextSize.fromStored(null), AppTextSize.normal);
  });
}
