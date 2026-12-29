// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/ui_features/chat/emoji/emoji_data.dart';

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

  test('the immutable catalogue follows category order', () {
    final characters = allEmoji.map((e) => e.emoji).toList();
    expect(characters, [
      for (final category in EmojiCategory.values)
        ...emojiIn(category).map((e) => e.emoji),
    ]);
    expect(characters.toSet(), hasLength(characters.length));
    expect(() => allEmoji.add(allEmoji.first), throwsUnsupportedError);
  });

  test(
    'Unicode variants are grouped under the right base and remain selectable',
    () {
      expect(allEmoji, hasLength(1914));
      expect(emojiByGlyph, hasLength(3944));
      expect(emojiByGlyph['👍🏽']?.emoji, '👍');
      expect(emojiByGlyph['🫱🏼‍🫲🏿']?.emoji, '🤝');
      expect(emojiByGlyph['👨🏻‍🐰‍👨🏼']?.emoji, '👯‍♂️');
      expect(emojiByGlyph.keys.every(isReactionEmoji), isTrue);
      expect(isReactionEmoji('😂😂'), isFalse);
      expect(kaomojiGroups.keys, KaomojiCategory.values);
      expect(
        kaomojiGroups.values.expand((v) => v).toSet().length,
        greaterThan(1500),
      );
    },
  );

  test('every reaction has a unique searchable name', () {
    final names = <String>{};
    for (final entry in allEmoji) {
      expect(names.add(entry.name), isTrue, reason: entry.name);
      expect(entry.name.trim(), isNotEmpty);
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
    expect(searchEmoji('赞', locale: 'zh').map((e) => e.emoji), contains('👍'));
    expect(searchEmoji('笑哭', locale: 'zh').map((e) => e.emoji), contains('😂'));
    expect(searchEmoji('红心', locale: 'zh').first.emoji, '❤️');
    final hearts = searchEmoji('heart').map((e) => e.emoji).toList();
    expect(hearts, contains('❤️'));
    expect(searchEmoji('red heart').first.emoji, '❤️');
    expect(searchEmoji('tear').map((e) => e.emoji), contains('😂'));
    expect(searchEmoji('heart').map((e) => e.emoji), hearts);
  });

  test('locale variants use their language and fall back to Unicode names', () {
    final heart = emojiByGlyph['❤️']!;
    expect(heart.localizedName('zh-CN'), '红心');
    expect(heart.localizedName('zh_Hans'), '红心');
    expect(heart.localizedName('xx'), heart.name);
    expect(searchEmoji('red heart', locale: 'zh').first, heart);
    expect(searchEmoji('红心', locale: 'xx'), isEmpty);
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
