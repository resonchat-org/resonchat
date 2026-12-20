// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui/theme.dart';

void main() {
  test('dynamic theme derives every role from the harmonized scheme', () {
    for (final brightness in Brightness.values) {
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF2A6FD6),
        brightness: brightness,
      );
      final theme = AppThemeTokens.fromMaterialYou(scheme);
      final colors = theme.extension<AppColors>()!;
      expect(colors.barBackground, scheme.primary);
      expect(colors.accent, scheme.primary);
      expect(colors.pageBackground, scheme.surface);
      expect(colors.peerBubble, scheme.surfaceContainerLow);
      expect(colors.ownBubble, scheme.primaryContainer);
      expect(colors.textPrimary, scheme.onSurface);
      expect(colors.textSecondary, scheme.onSurfaceVariant);
      expect(colors.separator, scheme.outlineVariant);
      expect(colors.unreadBadge, scheme.primary);
      expect(colors.danger, scheme.error);
      expect(theme.colorScheme, scheme);
    }
  });

  test('fixed accents seed a Material 3 tonal-spot scheme', () {
    final light = AppThemeTokens.light();
    final dark = AppThemeTokens.dark();
    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    expect(
      light.colorScheme.primary,
      ColorScheme.fromSeed(
        seedColor: const AppColors.light().accent,
        brightness: Brightness.light,
        dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
      ).primary,
    );
  });

  test('MD3E component shapes and motion are wired up', () {
    final theme = AppThemeTokens.light();
    final card = theme.cardTheme.shape! as RoundedRectangleBorder;
    expect(card.borderRadius, BorderRadius.circular(24));
    final dialog = theme.dialogTheme.shape! as RoundedRectangleBorder;
    expect(dialog.borderRadius, BorderRadius.circular(28));
    final sheet = theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
    expect(
      sheet.borderRadius,
      const BorderRadius.vertical(top: Radius.circular(28)),
    );
    expect(
      theme.floatingActionButtonTheme.shape,
      isA<RoundedRectangleBorder>(),
    );
    expect(theme.navigationBarTheme.indicatorColor, isNotNull);
  });
}
