// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/ui/chat/emoji_data.dart';

void main() {
  test('each tab has a distinct label and renderable entries', () {
    final labels = <String>{};
    for (final category in EmojiCategory.values) {
      expect(category.label, isNotEmpty);
      expect(labels.add(category.label), isTrue, reason: category.name);
      expect(emojiIn(category), isNotEmpty, reason: category.name);
      expect(isCategoryRenderable(category), isTrue, reason: category.name);
    }
  });

  test('the immutable catalogue follows category order and covers recents', () {
    final characters = allEmoji.map((e) => e.emoji).toList();
    expect(characters, [
      for (final category in EmojiCategory.values)
        if (category != EmojiCategory.recent)
          ...emojiIn(category).map((e) => e.emoji),
    ]);
    expect(characters.toSet(), hasLength(characters.length));
    expect(
      characters,
      containsAll(emojiIn(EmojiCategory.recent).map((e) => e.emoji)),
    );
    expect(() => allEmoji.add(allEmoji.first), throwsUnsupportedError);
  });

  test('every reaction has a unique searchable name', () {
    final names = <String>{};
    for (final entry in allEmoji) {
      expect(names.add(entry.name), isTrue, reason: entry.name);
      expect(entry.name, matches(r'^[a-z]+( [a-z]+)*$'));
      expect(isReactionEmoji(entry.emoji), isTrue, reason: entry.name);
    }
  });

  test(
    'reaction parsing accepts composed emoji and rejects isolated modifiers',
    () {
      expect(stripEmojiPresentationSelectors('❤️'), '❤');
      for (final emoji in ['❤', '❤️', '👍🏻', '🇩🇪', '🧑‍💻']) {
        expect(isReactionEmoji(emoji), isTrue, reason: emoji);
      }
      for (final text in [
        '',
        'test',
        '7',
        '!',
        '(＾▽＾)',
        '\u200D',
        '\uFE0F',
        '\u200D\uFE0F',
      ]) {
        expect(isRenderableEmoji(text), isFalse, reason: text);
        expect(isReactionEmoji(text), isFalse, reason: text);
      }
    },
  );

  test('search ranks exact matches before words and ignores case', () {
    expect(searchEmoji('Thumbs Up').single.emoji, '👍');
    final hearts = searchEmoji('heart').map((e) => e.emoji).toList();
    expect(hearts.first, '❤');
    expect(hearts, contains('❤️'));
    expect(searchEmoji('tear').single.emoji, '😂');
    expect(searchEmoji('heart').map((e) => e.emoji), hearts);
  });

  test('empty and unmatched queries yield no results', () {
    for (final query in ['', ' \t\n', 'zzzqqq']) {
      expect(searchEmoji(query), isEmpty, reason: query);
    }
  });

  test('limits preserve the ranking of distinct catalogue results', () {
    final hits = searchEmoji('a').map((e) => e.emoji).toList();
    expect(hits.length, inInclusiveRange(4, kSearchLimit));
    expect(hits.toSet(), hasLength(hits.length));
    expect(allEmoji.map((e) => e.emoji), containsAll(hits));
    expect(searchEmoji('a', limit: 3).map((e) => e.emoji), hits.take(3));
    expect(searchEmoji('a', limit: 0), isEmpty);
  });
}
