// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Extracts http(s) links from message bodies for the shared-media browser.
// Pure text helper so the browser and its tests agree on dedup and cleanup.

final RegExp _urlPattern = RegExp(
  r'https?://[^\s<>"'
  "'"
  r']+',
  caseSensitive: false,
);

/// Unique http(s) links in first-seen order. Trailing sentence punctuation is
/// stripped and the trailing `)` is dropped when it has no matching `(`.
List<String> extractMessageLinks(Iterable<String> bodies) {
  final seen = <String>{};
  final out = <String>[];
  for (final body in bodies) {
    for (final match in _urlPattern.allMatches(body)) {
      var url = match.group(0)!;
      while (url.isNotEmpty && '.,;:!?'.contains(url[url.length - 1])) {
        url = url.substring(0, url.length - 1);
      }
      while (url.endsWith(')') &&
          ')'.allMatches(url).length > '('.allMatches(url).length) {
        url = url.substring(0, url.length - 1);
      }
      if (url.length <= 'https://'.length) continue;
      if (seen.add(url)) out.add(url);
    }
  }
  return out;
}
