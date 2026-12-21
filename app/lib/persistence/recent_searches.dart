// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/persistence/prefs_database.dart';

extension RecentSearches on PrefsDatabase {
  Future<bool> _rememberSearches() async =>
      await getString('remember_queries') == '1';

  Future<({bool enabled, List<String> queries})> searchHistory() =>
      transaction(() async {
        final enabled = await _rememberSearches();
        return (
          enabled: enabled,
          queries: enabled ? await _queries() : <String>[],
        );
      });

  Future<List<String>> _queries() async {
    final raw = await getString('recent_queries');
    if (raw == null) return [];
    try {
      final items = jsonDecode(raw);
      if (items is! List) return [];
      return items
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty && s.length <= 256)
          .toSet()
          .take(10)
          .toList();
    } on FormatException {
      return [];
    }
  }

  Future<void> rememberQuery(String query) async {
    final text = query.trim();
    if (text.isEmpty || text.length > 256) return;
    await transaction(() async {
      if (!await _rememberSearches()) return;
      final previous = await _queries();
      await setString(
        'recent_queries',
        jsonEncode({text, ...previous}.take(10).toList()),
      );
    });
  }

  Future<void> enableSearches(bool value) => transaction(() async {
    await setString('remember_queries', value ? '1' : '0');
    if (!value) await remove('recent_queries');
  });
}
