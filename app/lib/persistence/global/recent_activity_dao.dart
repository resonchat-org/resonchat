// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/global/global_database.dart';

class RecentActivityDao extends DatabaseAccessor<GlobalDatabase> {
  RecentActivityDao(super.db);

  Future<bool> _rememberSearches() async =>
      await attachedDatabase.preferencesDao.getString('remember_queries') ==
      '1';

  Future<({bool enabled, List<String> queries})> searchHistory() =>
      transaction(() async {
        final enabled = await _rememberSearches();
        return (
          enabled: enabled,
          queries: enabled ? await _queries() : <String>[],
        );
      });

  Future<List<String>> _queries() async {
    final raw = await attachedDatabase.preferencesDao.getString(
      'recent_queries',
    );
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
      await attachedDatabase.preferencesDao.setString(
        'recent_queries',
        jsonEncode({text, ...previous}.take(10).toList()),
      );
    });
  }

  Future<void> enableSearches(bool value) => transaction(() async {
    await attachedDatabase.preferencesDao.setString(
      'remember_queries',
      value ? '1' : '0',
    );
    if (!value) await clearSearches();
  });
  Future<void> clearSearches() =>
      attachedDatabase.preferencesDao.remove('recent_queries');

  Future<int> bestScore() async =>
      int.tryParse(
        await attachedDatabase.preferencesDao.getString(
              'pref_disguise_2048_best',
            ) ??
            '',
      ) ??
      0;
  Future<void> saveBestScore(int value) => attachedDatabase.preferencesDao
      .setString('pref_disguise_2048_best', '$value');

  Future<List<String>?> quickReactions() async {
    final raw = await attachedDatabase.preferencesDao.getString(
      'pref_quick_reactions',
    );
    if (raw == null || raw.isEmpty) return null;
    final list = jsonDecode(raw);
    return list is List ? list.whereType<String>().toList() : null;
  }

  Future<void> saveQuickReactions(List<String> emoji) => attachedDatabase
      .preferencesDao
      .setString('pref_quick_reactions', jsonEncode(emoji));
}
