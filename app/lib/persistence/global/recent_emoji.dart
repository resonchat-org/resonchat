// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:logging/logging.dart';

import 'package:resonchat/persistence/global/global_database.dart';

/// Device-local keyboard history, independent of accounts and message history.
enum RecentEmoji {
  emoji('recent_emoji', 28),
  kaomoji('recent_kaomoji', 12);

  const RecentEmoji(this._key, this.limit);
  final String _key;
  final int limit;

  Future<List<String>> load() async {
    try {
      final raw = await globalDatabase.preferencesDao.getString(_key);
      if (raw == null) return [];
      final items = jsonDecode(raw);
      if (items is List) {
        return items.whereType<String>().toSet().take(limit).toList();
      }
    } catch (error, stack) {
      Logger('RecentEmoji').fine('Cannot load keyboard history', error, stack);
    }
    return [];
  }

  Future<void> remember(String value) async {
    try {
      final db = globalDatabase;
      await db.transaction(() async {
        final items = {value, ...await load()};
        await db.preferencesDao.setString(
          _key,
          jsonEncode(items.take(limit).toList()),
        );
      });
    } catch (error, stack) {
      Logger('RecentEmoji').fine('Cannot save keyboard history', error, stack);
    }
  }
}
