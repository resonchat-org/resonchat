// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

Widget wrap(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppThemeTokens.light(),
  // A Scaffold supplies the Material ancestor that InkWell-based widgets
  // (such as EncBadge) require.
  home: Scaffold(body: Center(child: child)),
);

void main() {
  test('dynamic theme derives every role from the harmonized scheme', () {
    for (final brightness in Brightness.values) {
      final scheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF2A6FD6),
        brightness: brightness,
      );
      final theme = AppThemeTokens.fromMaterialYou(scheme);
      final colors = theme.extension<AppColors>()!;
      final resolved = theme.colorScheme;
      expect(resolved.primary, scheme.primary);
      expect(resolved.onSurface, scheme.onSurface);
      expect(resolved.surfaceTint, scheme.primary);
      expect(colors.barBackground, resolved.primary);
      expect(colors.accent, resolved.primary);
      expect(colors.pageBackground, resolved.surface);
      expect(colors.peerBubble, resolved.secondaryContainer);
      expect(colors.ownBubble, resolved.tertiaryContainer);
      expect(colors.textPrimary, resolved.onSurface);
      expect(colors.textSecondary, resolved.onSurfaceVariant);
      expect(
        theme.expansionTileTheme.backgroundColor,
        resolved.surfaceContainer,
      );
      expect(theme.expansionTileTheme.backgroundColor, isNot(resolved.surface));
      for (final shape in [
        theme.expansionTileTheme.shape,
        theme.expansionTileTheme.collapsedShape,
      ]) {
        expect((shape! as RoundedRectangleBorder).side, BorderSide.none);
      }
      expect(theme.tabBarTheme.dividerHeight, 0);
      expect(
        theme.dividerTheme.color,
        resolved.outlineVariant.withValues(alpha: 0.28),
      );
      expect(colors.unreadBadge, resolved.primary);
      expect(colors.danger, resolved.error);
      expect(resolved.surface, isNot(scheme.surface));
    }
  });

  testWidgets('expanded groups use a tonal surface without a stroke', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        const ExpansionTile(title: Text('Groups'), children: [Text('Room')]),
      ),
    );
    Material group() => tester.widget<Material>(
      find
          .descendant(
            of: find.byType(ExpansionTile),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(group().color?.a, 0);
    await tester.tap(find.text('Groups'));
    await tester.pumpAndSettle();
    expect(find.text('Room'), findsOneWidget);
    expect(group().color, AppThemeTokens.light().colorScheme.surfaceContainer);
    expect((group().shape! as RoundedRectangleBorder).side, BorderSide.none);
    await tester.tap(find.text('Groups'));
    await tester.pumpAndSettle();
    expect(group().color?.a, 0);
  });

  test('fixed accents seed a vibrant Material 3 Monet scheme', () {
    final light = AppThemeTokens.light();
    final dark = AppThemeTokens.dark();
    expect(light.brightness, Brightness.light);
    expect(dark.brightness, Brightness.dark);
    final seeded = ColorScheme.fromSeed(
      seedColor: const AppColors.light().accent,
      brightness: Brightness.light,
      dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
    );
    expect(light.colorScheme.primary, seeded.primary);
    expect(light.colorScheme.surface, isNot(seeded.surface));
    expect(
      light.colorScheme.surfaceContainer,
      isNot(light.colorScheme.surface),
    );
  });

  test('MD3E component shapes and motion are wired up', () {
    final theme = AppThemeTokens.light();
    for (final border in [
      theme.inputDecorationTheme.enabledBorder,
      theme.inputDecorationTheme.focusedBorder,
      theme.inputDecorationTheme.errorBorder,
      theme.inputDecorationTheme.focusedErrorBorder,
    ]) {
      expect(
        (border! as OutlineInputBorder).borderRadius,
        BorderRadius.circular(AppDimens.inputRadius),
      );
    }
    final card = theme.cardTheme.shape! as RoundedRectangleBorder;
    expect(card.borderRadius, BorderRadius.circular(AppDimens.cardRadius));
    final dialog = theme.dialogTheme.shape! as RoundedRectangleBorder;
    expect(dialog.borderRadius, BorderRadius.circular(AppDimens.dialogRadius));
    final sheet = theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
    expect(
      sheet.borderRadius,
      const BorderRadius.vertical(top: Radius.circular(AppDimens.dialogRadius)),
    );
    expect(theme.navigationBarTheme.indicatorColor, isNotNull);
  });

  group('EncBadge', () {
    testWidgets('shows the selected encryption icon and label', (tester) async {
      await tester.pumpWidget(
        wrap(const EncBadge(label: 'PQ', icon: Icons.lock, locked: true)),
      );
      expect(find.text('PQ'), findsOneWidget);
      expect(tester.getSize(find.byIcon(Icons.lock)), const Size.square(14));
    });

    testWidgets('compact encryption action keeps its toolbar target', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(
          const EncBadge(
            label: 'PQ',
            icon: Icons.lock,
            locked: true,
            compact: true,
          ),
        ),
      );
      expect(tester.getSize(find.byIcon(Icons.lock)), const Size.square(20));
      expect(
        tester.getSize(find.byType(IconButton)).width,
        greaterThanOrEqualTo(40),
      );
    });

    testWidgets('shows an open lock when unencrypted', (tester) async {
      await tester.pumpWidget(
        wrap(
          const EncBadge(
            label: 'Unencrypted',
            icon: Icons.lock_open_outlined,
            locked: false,
          ),
        ),
      );
      expect(find.byIcon(Icons.lock_open_outlined), findsOneWidget);
    });
  });

  group('theme', () {
    test('light and dark differ on every surface token', () {
      const light = AppColors.light();
      const dark = AppColors.dark();
      expect(light.pageBackground, isNot(dark.pageBackground));
      expect(light.ownBubble, isNot(dark.ownBubble));
      expect(light.peerBubble, isNot(dark.peerBubble));
      expect(light.textPrimary, isNot(dark.textPrimary));
    });

    test('body text stays readable against its bubble in both themes', () {
      double ratio(Color a, Color b) {
        final la = a.computeLuminance(), lb = b.computeLuminance();
        final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
        return (hi + 0.05) / (lo + 0.05);
      }

      const light = AppColors.light();
      expect(ratio(light.textPrimary, light.ownBubble), greaterThan(7.0));
      expect(ratio(light.textPrimary, light.peerBubble), greaterThan(7.0));

      const dark = AppColors.dark();
      expect(ratio(dark.textPrimary, dark.ownBubble), greaterThan(4.5));
      expect(ratio(dark.textPrimary, dark.peerBubble), greaterThan(4.5));
    });
  });
}
