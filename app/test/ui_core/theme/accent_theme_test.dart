// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Outgoing bubbles follow the accent instead of a frozen green: with a violet
// header the old bubbles read as a second theme colour.

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/accent_theme.dart';
import 'package:resonchat/ui_core/theme/text_scale.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

class _FixedTextSize extends TextSizeNotifier {
  _FixedTextSize(this.size);
  final AppTextSize size;

  @override
  AppTextSize build() => size;
}

class _NonlinearScaler extends TextScaler {
  const _NonlinearScaler();

  @override
  double scale(double fontSize) =>
      fontSize <= 14 ? fontSize * 2 : 28 + (fontSize - 14) * 1.25;

  @override
  double get textScaleFactor => 2;
}

double _luminance(Color c) {
  double f(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return f(c.r) * 0.2126 + f(c.g) * 0.7152 + f(c.b) * 0.0722;
}

double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    test('bubble foregrounds meet WCAG AA on final $brightness surfaces', () {
      final light = brightness == Brightness.light;
      // Reproduce the audited low-contrast mention/link combination. The
      // input is a controlled scheme, not a platform wallpaper snapshot.
      final input =
          ColorScheme.fromSeed(
            seedColor: const Color(0xFF6750A4),
            brightness: brightness,
          ).copyWith(
            surface: light ? const Color(0xFFFFFBFE) : const Color(0xFF1C1B1F),
            primary: light ? const Color(0xFF6750A4) : const Color(0xFFD0BCFF),
            onSurfaceVariant: light
                ? const Color(0xFF49454F)
                : const Color(0xFFCAC4D0),
          );
      final simulated = AppThemeTokens.fromMaterialYou(input).colorScheme;
      final schemes = [
        simulated,
        for (final accent in AccentColor.values)
          themeForAccent(
            preference: AccentPreference.fixed(accent),
            brightness: brightness,
          ).colorScheme,
      ];
      for (final scheme in schemes) {
        for (final (mine, mentioned) in [
          (false, false),
          (false, true),
          (true, false),
          (true, true),
        ]) {
          final bubble = BubbleColors.message(
            scheme,
            mine: mine,
            mentionsMe: mentioned,
          );
          final expected = mine
              ? scheme.primaryContainer
              : mentioned
              ? Color.alphaBlend(
                  scheme.primary.withValues(alpha: .14),
                  scheme.surfaceContainerHigh,
                )
              : scheme.surfaceContainerHigh;
          expect(bubble.background, expected);
          if (identical(scheme, simulated) && mentioned && !mine) {
            expect(_contrast(scheme.primary, expected), lessThan(4.5));
          }
          expect(
            bubble.quote.background,
            Color.alphaBlend(scheme.onSurface.withValues(alpha: .07), expected),
          );
          for (final colors in [bubble, bubble.quote, bubble.unframed]) {
            expect(colors.bubbleStamp.r, colors.bubbleStamp.g);
            expect(colors.bubbleStamp.g, colors.bubbleStamp.b);
            for (final ink in [
              colors.bubbleStamp,
              colors.bubbleBody,
              colors.bubbleLink,
              colors.bubbleMeta,
              colors.bubbleError,
              colors.senderLabel(colors.background),
              colors.senderLabel(Colors.green),
            ]) {
              expect(ink.a, 1);
              expect(
                _contrast(ink, colors.background),
                greaterThanOrEqualTo(4.5),
                reason:
                    '$ink on ${colors.background} (mine: $mine, mention: $mentioned)',
              );
            }
            if (_contrast(scheme.primary, colors.background) >= 4.5) {
              expect(colors.bubbleLink, scheme.primary);
            }
          }
        }
      }
    });
  }

  testWidgets('app sizing preserves platform scaling for each font size', (
    tester,
  ) async {
    for (final size in AppTextSize.values) {
      for (final system in const [
        TextScaler.linear(1),
        TextScaler.linear(1.3),
        TextScaler.linear(1.5),
        TextScaler.linear(2),
        _NonlinearScaler(),
      ]) {
        late TextScaler actual;
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(size),
            overrides: [
              textSizeProvider.overrideWith(() => _FixedTextSize(size)),
            ],
            child: MediaQuery(
              data: MediaQueryData(textScaler: system),
              child: AppTextScale(
                child: Builder(
                  builder: (context) {
                    actual = MediaQuery.textScalerOf(context);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        if (size == AppTextSize.normal) expect(actual, same(system));
        for (final fontSize in [11.0, 16.0, 32.0]) {
          expect(
            actual.scale(fontSize),
            closeTo(system.scale(fontSize) * size.scale, 1e-8),
          );
        }
      }
    }
  });

  test('every accent tints its own bubble', () {
    for (final accent in AccentColor.values) {
      final light = accent.tgColors(Brightness.light);
      final dark = accent.tgColors(Brightness.dark);
      expect(
        light.ownBubble,
        isNot(const AppColors.light().ownBubble),
        reason: '${accent.stored} kept the old green bubble',
      );
      expect(light.ownBubble, isNot(light.peerBubble));
      expect(dark.ownBubble, isNot(dark.peerBubble));
      // A wash of the accent on the page background stays much nearer the
      // page than the accent itself; a solid accent bubble would fail here.
      expect(
        _contrast(light.ownBubble, light.pageBackground),
        lessThan(_contrast(light.accent, light.pageBackground)),
      );
    }
  });

  test('the violet accent no longer produces a green bubble', () {
    final colors = AccentColor.violet.tgColors(Brightness.light);
    // Green means g > r and g > b; the violet wash is blue-dominant instead.
    expect(colors.ownBubble.b, greaterThan(colors.ownBubble.g));
  });

  test('message text keeps its contrast on the tinted bubble', () {
    for (final accent in AccentColor.values) {
      final light = accent.tgColors(Brightness.light);
      final dark = accent.tgColors(Brightness.dark);
      expect(
        _contrast(light.textPrimary, light.ownBubble),
        greaterThan(7.0),
        reason: '${accent.stored} light',
      );
      expect(
        _contrast(dark.textPrimary, dark.ownBubble),
        greaterThan(4.5),
        reason: '${accent.stored} dark',
      );
    }
  });
}
