// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/read_ring.dart';

void main() {
  for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
    testWidgets('only unread rings are gray in ${theme.brightness}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Row(
            children: [
              ReadRing(fraction: 0),
              ReadRing(fraction: .25),
              ReadRing(fraction: 1),
            ],
          ),
        ),
      );
      final rings = find.byType(ReadRing);
      const green = Color(0xFF4FAE4E);
      expect(rings.at(0), paints..circle(color: const Color(0xFF929AA2)));
      expect(
        rings.at(1),
        paints
          ..circle(color: green)
          ..arc(color: green),
      );
      expect(
        rings.at(2),
        paints
          ..circle(color: green)
          ..path(color: green),
      );
    });
  }
}
