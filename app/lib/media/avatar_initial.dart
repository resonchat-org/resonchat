// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart' show Color, Colors, HSLColor;

/// Placeholder fill: the tint at 22% over white.
///
/// The circle stays opaque. A translucent tint would show the page, or an
/// account halo, through the letter.
Color avatarFill(Color colour) =>
    Color.alphaBlend(colour.withValues(alpha: 0.22), Colors.white);

/// A stable colour for [jid], derived from the JID itself.
///
/// Deterministic from the address rather than from the display name, because a
/// contact can rename themselves: the circle beside their name would otherwise
/// change colour when they changed their nickname, which looks like a different
/// person arrived.
Color tintFor(String jid, Color fallback) {
  var hash = 0;
  for (final unit in jid.toLowerCase().codeUnits) {
    // FNV-1a: small, well-distributed, and cheap enough to run on every list
    // row without a visible cost.
    hash = ((hash ^ unit) * 0x01000193) & 0x7FFFFFFF;
  }
  if (hash == 0) return fallback;
  final hue = (hash % 360).toDouble();
  return HSLColor.fromAHSL(1, hue, 0.55, 0.5).toColor();
}

/// The initial letter shown when there is no avatar.
///
/// Uses the nickname when the contact has one, so "Alex Chen" gives A rather
/// than the X of a bare JID — the whole point of a nickname is that it should
/// be what identifies the person.
String avatarInitial(String title, String jid) {
  final source = title.trim().isNotEmpty ? title.trim() : jid;
  if (source.isEmpty) return '?';
  // Find the first letter rather than taking source[0]: a nickname in Chinese,
  // Japanese or Korean starts with a character whose first UTF-16 unit is a
  // lone surrogate, and `substring(0, 1)` on that produces a broken glyph.
  for (final rune in source.runes) {
    if (_isLetter(rune)) return String.fromCharCode(rune).toUpperCase();
  }
  return String.fromCharCode(source.runes.first).toUpperCase();
}

bool _isLetter(int rune) {
  // Latin, Greek, Cyrillic, Hebrew, Arabic and the CJK-ish ranges we actually
  // meet. Numbers and punctuation are skipped so a nickname like "404" still
  // falls through to something readable rather than showing "4".
  return (rune >= 0x41 && rune <= 0x5A) ||
      (rune >= 0x61 && rune <= 0x7A) ||
      (rune >= 0xC0 && rune <= 0x24F) ||
      (rune >= 0x370 && rune <= 0x5FF) ||
      (rune >= 0x600 && rune <= 0x6FF) ||
      (rune >= 0x4E00 && rune <= 0x9FFF) ||
      (rune >= 0x3040 && rune <= 0x30FF) ||
      (rune >= 0xAC00 && rune <= 0xD7AF);
}
