// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

/// Languages competing within each script. Unique scripts need no model.
const profileGroups = {
  'Latin':
      'af az bs ca cs cy da de en es et eu fi fil fr ga hr hu id is it lt lv '
      'ms nb nl nn pl pt ro sk sl sq sv sw tr vi',
  'Cyrillic': 'be bg kk mk mn ru sr uk',
  'Arabic': 'ar fa ur',
  'Devanagari': 'hi mr',
};

final profileScripts = {
  for (final group in profileGroups.entries)
    for (final language in group.value.split(' ')) language: group.key,
};

/// Zero marks a word boundary. The generator checks for collisions within
/// each profile. Only letters from the profile script are scored.
int pairId(int left, int right) => ((left & 0xfff) << 12) | (right & 0xfff);

/// A sorted table of 24-bit letter pairs and signed log odds (1/16 bit).
/// Positive scores favour other languages using the same script.
class LanguageProfile {
  LanguageProfile(this.language, this._data) {
    if (_data.lengthInBytes != size) {
      throw const FormatException('Unexpected language profile size');
    }
  }

  static const size = 256 * 4;
  final String language;
  final ByteData _data;

  int _weight(int left, int right) {
    final id = pairId(left, right);
    var low = 0;
    var high = size ~/ 4;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final entry = _data.getUint32(mid * 4);
      final pair = entry >>> 8;
      if (pair == id) return (entry & 255).toSigned(8);
      if (pair < id) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return 0;
  }

  static final _word = RegExp(r'\p{L}[\p{L}\p{M}]*', unicode: true);
  static final _otherLetters = {
    for (final script in profileGroups.keys)
      script: RegExp('(?=\\p{L})\\P{Script=$script}', unicode: true),
  };

  /// Do not override a mixed-script veto. Require evidence across words.
  bool looksForeign(String prose) {
    if (prose.length < 12) return false;
    final other = _otherLetters[profileScripts[language]];
    if (other == null || other.hasMatch(prose)) return false;
    var letters = 0;
    var words = 0;
    String? firstClue;
    var distinctClues = false;
    var total = 0;
    for (final match in _word.allMatches(prose)) {
      // Bound synchronous scoring and allocations on pasted text. Never
      // split the last word or skip the full-message script veto above.
      if (match.end > 512) break;
      final word = match[0]!.toLowerCase();
      var previous = 0;
      var score = 0;
      for (final rune in word.runes) {
        score += _weight(previous, rune);
        previous = rune;
        letters++;
      }
      score += _weight(previous, 0);
      total += score;
      // A single unusual name or repeated token must not decide a message.
      if (word.length > 1 && score >= 16) {
        firstClue ??= word;
        if (word != firstClue) distinctClues = true;
      }
      words++;
    }
    // Require one bit from each of two different words and positive
    // evidence overall (at least 1/16 bit per pair, including boundaries).
    return letters >= 12 &&
        words >= 3 &&
        distinctClues &&
        total >= letters + words;
  }
}
