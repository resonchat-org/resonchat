// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/message_links.dart';

void main() {
  test('extracts unique http links and strips trailing punctuation', () {
    final links = extractMessageLinks([
      'look https://example.org/a, and https://example.org/a again',
      'wiki (https://en.wikipedia.org/wiki/XMPP).',
      'not a link ftp://example.org/x',
      'two https://a.example/x https://b.example/y).',
      'short http://',
    ]);
    expect(links, [
      'https://example.org/a',
      'https://en.wikipedia.org/wiki/XMPP',
      'https://a.example/x',
      'https://b.example/y',
    ]);
  });
}
