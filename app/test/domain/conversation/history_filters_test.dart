// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/conversation/conversation.dart';

void main() {
  test('filters combine sender, half-open local dates and attachment type', () {
    final filter = (
      sender: 'Alice',
      start: DateTime(2026, 1, 2),
      end: DateTime(2026, 1, 3),
      type: HistoryType.image,
      allMatches: false,
    );
    bool match(int day, String author, String mime) => filter.matches(
      author: author,
      time: DateTime(2026, 1, day),
      body: '',
      mime: mime,
      attached: true,
    );
    expect(match(2, '@alice:example.org', 'image/png'), isTrue);
    expect(match(3, 'Alice', 'image/png'), isFalse);
    expect(match(2, 'Bob', 'image/png'), isFalse);
    expect(match(2, 'Alice', 'audio/aac'), isFalse);
  });
}
