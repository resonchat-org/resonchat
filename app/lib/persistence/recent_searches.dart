// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/persistence/prefs_database.dart';

extension RecentSearches on PrefsDatabase {
  Future<bool> rememberSearches() async =>
      await getString('remember_queries') == '1';
  Future<List<String>> recentSearches() async {
    if (!await rememberSearches()) return [];
    final raw = await getString('recent_queries');
    return raw == null ? [] : (jsonDecode(raw) as List).cast<String>();
  }

  Future<void> rememberQuery(String query) async {
    final text = query.trim();
    if (text.isEmpty || text.length > 256) return;
    await transaction(() async {
      if (!await rememberSearches()) return;
      final previous = await recentSearches();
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
