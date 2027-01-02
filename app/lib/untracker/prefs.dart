// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pre-send tracking check preference (warn before replace; no silent mode).

import 'package:resonchat/persistence/global/global_database.dart';

const prefRemoveTrackingEnabledKey = 'pref_remove_tracking_enabled';

Future<bool> loadRemoveTrackingEnabled([GlobalDatabase? prefs]) async {
  final db = prefs ?? globalDatabase;
  return db.preferencesDao.readBool(
    prefRemoveTrackingEnabledKey,
    defaultValue: false,
    strictDefaultValue: true,
  );
}

Future<void> saveRemoveTrackingEnabled(
  bool enabled, [
  GlobalDatabase? prefs,
]) async {
  final db = prefs ?? globalDatabase;
  await db.preferencesDao.setString(
    prefRemoveTrackingEnabledKey,
    enabled ? '1' : '0',
  );
}
