// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Translation display helpers and legacy storage markers. Older versions
// stored outgoing originals as message translations.

final _languageSeparator = RegExp('[-_]');
String _primaryLanguage(String tag) =>
    tag.trim().toLowerCase().split(_languageSeparator).first;

/// Marker for originals saved by older versions, not a language tag.
const kLocalOriginalLang = 'original';

/// A detected source language worth storing, or null.
String? languageTag(String? raw) {
  if (raw == null) return null;
  final primary = _primaryLanguage(raw);
  if (primary.length < 2 || primary == 'auto' || primary == 'und') return null;
  return primary;
}

/// One stored translation considered for UI display.
typedef TranslationDisplayRow = ({
  String lang,
  String text,
  String engine,
  String by,
});

/// The translation whose language matches [uiLanguageCode], if any.
///
/// An exact tag wins over a primary-subtag match (`zh` over `zh-Hans` when
/// the UI is `zh` only if both exist — exact `zh` is preferred). Rows that
/// hold a locally kept original are skipped.
TranslationDisplayRow? translationMatchingUi(
  Iterable<TranslationDisplayRow> rows,
  String uiLanguageCode,
) {
  final ui = uiLanguageCode.trim().toLowerCase();
  if (ui.isEmpty) return null;
  final primary = _primaryLanguage(ui);
  TranslationDisplayRow? loose;
  for (final row in rows) {
    if (row.lang == kLocalOriginalLang) continue;
    if (row.text.trim().isEmpty) continue;
    if (row.lang.trim().toLowerCase() == ui) return row;
    if (loose == null && _primaryLanguage(row.lang) == primary) {
      loose = row;
    }
  }
  return loose;
}

/// Translation strip under a bubble: body plus optional engine / source marks.
///
/// Direct (sender's own) leaves [source] empty. Peertrans sets a nick; local
/// translate sets a localized "Local" label. [engine] is shown whenever set.
class BubbleTranslation {
  const BubbleTranslation({
    required this.text,
    this.engine = '',
    this.source = '',
  });

  /// Translated (or local-original) body.
  final String text;

  /// Engine name (XEP-0171 or local backend).
  final String engine;

  /// Attribution: empty (Direct), peer nick, or localized "Local".
  final String source;

  /// Leading mark shown before the body (`DeepL(alice)` / `DeepL`).
  String get marker {
    final eng = engine.trim();
    final src = source.trim();
    if (eng.isEmpty) return src;
    if (src.isEmpty) return eng;
    return '$eng($src)';
  }

  bool get isEmpty => text.trim().isEmpty && marker.isEmpty;
}
