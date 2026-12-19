// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The design tokens.
//
// These tests are about **legibility**, because that is the property of a colour
// set that actually fails in the field. A palette that looks fine in a design
// review is routinely unreadable on a cheap panel in sunlight, and a chat
// transcript where you cannot read the timestamp is a chat transcript you will
// get support requests about.
//
// The contrast thresholds are WCAG 2.1: 4.5:1 for body text, 3:1 for large
// text and for non-text UI that carries meaning (a badge, an icon). Both are
// checked here so a future palette edit cannot silently regress them.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui/design_tokens.dart';

/// Relative luminance per WCAG 2.1.
double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/// Contrast ratio between two opaque colours, 1.0 to 21.0.
double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

ColorScheme _scheme(Brightness b) =>
    ColorScheme.fromSeed(seedColor: const Color(0xFF2A6FD6), brightness: b);

void main() {
  final palettes = {
    'dark': XColors.dark(_scheme(Brightness.dark)),
    'light': XColors.light(_scheme(Brightness.light)),
  };

  for (final MapEntry(key: name, value: x) in palettes.entries) {
    test('$name palette meets contrast thresholds', () {
      for (final (role, foreground, background, minimum) in [
        ('primary', x.textPrimary, x.canvas, 4.5),
        ('secondary on canvas', x.textSecondary, x.canvas, 4.5),
        ('secondary on surface', x.textSecondary, x.surface, 4.5),
        ('own message', x.onOwnBubble, x.ownBubble, 4.5),
        ('peer message', x.onPeerBubble, x.peerBubble, 4.5),
        ('badge count', x.onAccent, x.unreadBadge, 4.5),
        ('tertiary', x.textTertiary, x.canvas, 3.0),
        ('accent', x.accent, x.canvas, 3.0),
        ('danger', x.danger, x.canvas, 3.0),
        ('online', x.online, x.canvas, 3.0),
      ]) {
        expect(
          _contrast(foreground, background),
          greaterThanOrEqualTo(minimum),
          reason: role,
        );
      }
    });
    test('$name surfaces, bubbles and separators remain distinct', () {
      expect(x.canvas, isNot(x.surface));
      expect(x.surface, isNot(x.surfaceRaised));
      expect(x.ownBubble, isNot(x.peerBubble));
      expect(_contrast(x.separator, x.canvas), inExclusiveRange(1.05, 3.0));
    });
  }

  group('dark palette specifics', () {
    final x = XColors.dark(_scheme(Brightness.dark));

    test('the canvas is not pure black', () {
      // Pure #000 on an OLED smears glyph edges and makes a bubble shadow
      // undetectable, so the bubble loses its separation from the page.
      expect(x.canvas, isNot(const Color(0xFF000000)));
      // ...but it must still be dark, or it is not a dark theme.
      expect(_luminance(x.canvas), lessThan(0.02));
    });

    test('the shadow is darker than the canvas so it can do its job', () {
      expect(_luminance(x.shadow), lessThan(_luminance(x.canvas)));
    });

    test('the own-bubble colour is tinted toward the accent', () {
      // A grey own-bubble on a dark page reads as "incoming, but darker",
      // which is exactly backwards.
      expect(x.ownBubble.b, greaterThan(x.ownBubble.r));
    });
  });

  group('copyWith and lerp keep the palette intact', () {
    test('copyWith changes only what it is given', () {
      final x = XColors.dark(_scheme(Brightness.dark));
      final changed = x.copyWith(danger: const Color(0xFFFF0000));
      expect(changed.danger, const Color(0xFFFF0000));
      expect(changed.canvas, x.canvas);
      expect(changed.foregrounds.keys, x.foregrounds.keys);
    });

    test('lerp is total — no role is left behind', () {
      // A lerp that dropped a role would compile fine and produce an
      // invisible colour at t = 0.5 in production only.
      final a = XColors.dark(_scheme(Brightness.dark));
      final b = XColors.light(_scheme(Brightness.light));
      final mid = a.lerp(b, 0.5);
      for (final key in a.foregrounds.keys) {
        expect(mid.foregrounds[key], isNotNull, reason: key);
      }
      expect(mid.canvas, isNot(a.canvas));
      expect(mid.canvas, isNot(b.canvas));
    });
  });

  test('spacing grows in whole grid units', () {
    const steps = [
      XDimens.xs,
      XDimens.sm,
      XDimens.md,
      XDimens.lg,
      XDimens.xl,
      XDimens.xxl,
    ];
    for (final step in steps) {
      expect(step % XDimens.unit, 0, reason: '$step is off-grid');
    }
    for (var i = 1; i < steps.length; i++) {
      expect(steps[i], greaterThan(steps[i - 1]));
    }
  });

  test('type sizes decrease from display to caption', () {
    // Descending, not ascending: display is the largest and caption the
    // smallest. The assertion was originally written the other way round,
    // which would have passed for any scale that happened to be increasing —
    // including one whose names were shuffled.
    const type = [
      XDimens.typeDisplay,
      XDimens.typeTitle,
      XDimens.typeHeadline,
      XDimens.typeBody,
      XDimens.typeLabel,
      XDimens.typeCaption,
    ];
    for (var i = 1; i < type.length; i++) {
      expect(
        type[i],
        lessThan(type[i - 1]),
        reason: 'step $i is not smaller than the one before it',
      );
    }
  });

  test('caption is still legible, not merely smaller', () {
    // Below about 11sp glyphs stop being distinguishable on a low-density
    // panel; below 10 they do not survive a screenshot.
    expect(XDimens.typeCaption, greaterThanOrEqualTo(11));
    expect(XDimens.typeBody, greaterThanOrEqualTo(15));
  });
}
