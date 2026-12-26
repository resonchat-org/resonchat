// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;

import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/glass_surface.dart';

void main() {
  test('glass fills follow the active Material palette', () {
    for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
      final scheme = theme.colorScheme;
      final chrome = glassFillColor(scheme);
      final menu = glassMenuFillColor(scheme);
      expect(chrome.withValues(alpha: 1), scheme.surfaceContainerHigh);
      expect(menu.withValues(alpha: 1), scheme.surfaceContainerHigh);
      expect(chrome.a, lessThan(0.9));
      expect(menu.a, greaterThanOrEqualTo(chrome.a));
    }
  });

  testWidgets('GlassSurface uses the shared Nagram-style LiquidGlass engine', (
    tester,
  ) async {
    final theme = AppThemeTokens.light();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: GlassHost(
          child: Scaffold(
            body: Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: Color(0xFF88AACC)),
                ),
                Center(
                  child: GlassSurface(
                    radius: 22,
                    menu: true,
                    child: const SizedBox(
                      width: 180,
                      height: 48,
                      child: Text('glass'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 20));

    final hosts = find.byType(prism.LiquidGlassHost);
    expect(hosts, findsOneWidget);
    expect(find.byType(prism.LiquidGlassScope), findsOneWidget);
    final pane = tester.widget<prism.LiquidGlass>(
      find.byType(prism.LiquidGlass),
    );
    expect(pane.borderRadius, BorderRadius.circular(22));
    expect(pane.style.refraction, 0);
    expect(pane.style.bevel, 0);
    expect(pane.style.dispersion, 0);
    expect(pane.style.blur, kGlassMenuBlurSigma);
    expect(pane.style.tint, glassMenuFillColor(theme.colorScheme));
    expect(pane.shadows, isNotEmpty);
    expect(find.text('glass'), findsOneWidget);
  });
}
