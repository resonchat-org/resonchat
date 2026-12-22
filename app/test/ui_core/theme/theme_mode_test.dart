// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/accent_theme.dart';

void main() {
  test('theme mode preference round-trips and defaults to system', () {
    expect(themeModeStored(ThemeMode.system), 'system');
    expect(themeModeStored(ThemeMode.light), 'light');
    expect(themeModeStored(ThemeMode.dark), 'dark');
    expect(themeModeFromStored('light'), ThemeMode.light);
    expect(themeModeFromStored('dark'), ThemeMode.dark);
    expect(themeModeFromStored('system'), ThemeMode.system);
    expect(themeModeFromStored(null), ThemeMode.system);
    expect(themeModeFromStored('bogus'), ThemeMode.system);
  });
}
