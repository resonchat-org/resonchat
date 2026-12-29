// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part 'generated/emoji_catalogue.dart';

enum KaomojiCategory {
  happy,
  cute,
  love,
  animals,
  surprise,
  cheer,
  sad,
  angry,
  sleep,
  food,
  other,
}

/// Static categories only. Recent picks come from local preferences.
enum EmojiCategory {
  smileys('Smileys'),
  people('People'),
  animals('Animals'),
  food('Food'),
  activity('Activity'),
  travel('Travel'),
  objects('Objects'),
  symbols('Symbols'),
  flags('Flags');

  const EmojiCategory(this.label);

  final String label;
}

typedef _Annotation = ({String name, String keywords});

Map<String, _Annotation> _forLocale(String locale) {
  final tag = locale.replaceAll('-', '_');
  return _annotations[tag] ?? _annotations[tag.split('_').first] ?? const {};
}

class EmojiEntry {
  const EmojiEntry(this.emoji, this.name, [this.variants = const []]);

  final String emoji;
  final String name;
  final List<String> variants;

  String localizedName(String locale) {
    final title = _forLocale(locale)[emoji]?.name;
    return title == null || title.isEmpty ? name : title;
  }
}

/// The entries filed under [category], in catalogue order.
List<EmojiEntry> emojiIn(EmojiCategory category) => _catalogue[category]!;

/// Every entry exactly once, in catalogue order.
final List<EmojiEntry> allEmoji = List<EmojiEntry>.unmodifiable(<EmojiEntry>[
  for (final category in EmojiCategory.values) ...emojiIn(category),
]);

const int kSearchLimit = 60;

/// Exact hits precede word hits, prefixes and substrings in catalogue order.
List<EmojiEntry> searchEmoji(
  String query, {
  String locale = 'en',
  int limit = kSearchLimit,
}) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty || limit <= 0) return const [];
  final translations = _forLocale(locale);
  final separator = RegExp(r'[: ,\-]+');
  final ranks = List.generate(5, (_) => <EmojiEntry>[]);
  for (final entry in allEmoji) {
    final name = entry.name.toLowerCase();
    final annotation = translations[entry.emoji];
    final title = annotation?.name.toLowerCase() ?? '';
    final full = annotation == null
        ? name
        : '$name $title ${annotation.keywords.toLowerCase()}';
    if (!full.contains(needle) && entry.emoji != needle) continue;
    final words = full.split(separator);
    final rank = name == needle || title == needle || entry.emoji == needle
        ? 0
        : words.contains(needle)
        ? 1
        : name.startsWith(needle) || title.startsWith(needle)
        ? 2
        : words.any((word) => word.startsWith(needle))
        ? 3
        : 4;
    ranks[rank].add(entry);
  }
  return ranks.expand((r) => r).take(limit).toList(growable: false);
}

final Map<String, EmojiEntry> emojiByGlyph = {
  for (final entry in allEmoji)
    for (final glyph in [entry.emoji, ...entry.variants]) glyph: entry,
};

final _normalizedEmoji = emojiByGlyph.keys
    .map(stripEmojiPresentationSelectors)
    .toSet();

bool isRenderableEmoji(String value) => isReactionEmoji(value);

bool isReactionEmoji(String value) =>
    _normalizedEmoji.contains(stripEmojiPresentationSelectors(value));

bool isCategoryRenderable(EmojiCategory category) =>
    emojiIn(category).every((e) => isRenderableEmoji(e.emoji));

const _vs15 = 0xfe0e;
const _vs16 = 0xfe0f;

/// Strip leading/trailing emoji presentation selectors (U+FE0E / U+FE0F).
///
/// Matches Gajim's `normalize_reactions`: reactions must render as emoji, so
/// the selectors are redundant and stripping them unifies `❤` / `❤️`.
String stripEmojiPresentationSelectors(String value) {
  final runes = value.runes.toList(growable: false);
  var start = 0;
  var end = runes.length;
  while (start < end && (runes[start] == _vs15 || runes[start] == _vs16)) {
    start++;
  }
  while (end > start && (runes[end - 1] == _vs15 || runes[end - 1] == _vs16)) {
    end--;
  }
  if (start == 0 && end == runes.length) return value;
  return String.fromCharCodes(runes.sublist(start, end));
}
