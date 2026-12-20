// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/matrix/spaces.dart';

void main() {
  test(
    'space traversal rejects ancestors and terminates in a preexisting cycle',
    () {
      const graph = {
        'a': ['b'],
        'b': ['c'],
        'c': ['b', 'd'],
      };
      Iterable<String> children(String id) => graph[id] ?? const [];
      expect(wouldCycle('d', 'a', children), isTrue);
      expect(wouldCycle('a', 'a', children), isTrue);
      expect(wouldCycle('other', 'a', children), isFalse);
    },
  );
}
