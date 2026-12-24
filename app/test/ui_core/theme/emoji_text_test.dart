// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/theme/theme.dart';

void main() {
  test('mixed text colors only emoji clusters, leaving digits normal', () {
    const base = TextStyle(fontSize: 16, color: Colors.black);
    final spans = colorEmojiSpans(
      '12 😀 34',
      style: base,
    ).cast<TextSpan>().toList();
    expect(spans.map((s) => s.text).join(), '12 😀 34');
    expect(spans.map((s) => s.text).toList(), ['12 ', '😀', ' 34']);
    expect(spans[0].style!.fontFamily, isNot('Noto Color Emoji'));
    expect(spans[1].style!.fontFamily, 'Noto Color Emoji');
    expect(spans[2].style!.fontFamily, isNot('Noto Color Emoji'));
    expect(spans[1].style!.fontSize, 16);
  });

  test('emoji-only text uses the color emoji family for the whole run', () {
    const base = TextStyle(fontSize: 30);
    final span = colorEmojiSpan('😘', style: base);
    expect(span.text, '😘');
    expect(span.style!.fontFamily, 'Noto Color Emoji');
    expect(span.style!.fontSize, 30);
  });

  test('keycap digits are emoji but bare digits are not', () {
    const base = TextStyle(fontSize: 16);
    final spans = colorEmojiSpans(
      '1 vs 1️⃣',
      style: base,
    ).cast<TextSpan>().toList();
    expect(spans.first.style!.fontFamily, isNot('Noto Color Emoji'));
    expect(spans.last.style!.fontFamily, 'Noto Color Emoji');
  });
}
