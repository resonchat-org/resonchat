// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Limit a preview to [max] UTF-16 units without splitting a surrogate pair.
String truncatePreview(String text, int max) {
  if (text.length <= max) return text;
  var end = max - 1;
  if ((text.codeUnitAt(end) & 0xfc00) == 0xdc00) end--;
  return '${text.substring(0, end).trimRight()}…';
}
