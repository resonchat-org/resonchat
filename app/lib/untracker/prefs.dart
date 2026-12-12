// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pre-send tracking check preference (warn before replace; no silent mode).

import 'package:resonchat/persistence/prefs_database.dart';

const prefRemoveTrackingEnabledKey = 'pref_remove_tracking_enabled';

Future<bool> loadRemoveTrackingEnabled([PrefsDatabase? prefs]) async {
  final db = prefs ?? appPrefs;
  final raw = await db.getString(prefRemoveTrackingEnabledKey);
  return raw == '1';
}

Future<void> saveRemoveTrackingEnabled(
  bool enabled, [
  PrefsDatabase? prefs,
]) async {
  final db = prefs ?? appPrefs;
  await db.setString(prefRemoveTrackingEnabledKey, enabled ? '1' : '0');
}
