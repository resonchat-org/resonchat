// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Monocles `show_thread_feature` / `follow_thread_in_channel` (both default off).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/persistence/prefs_database.dart';

const prefShowThreadFeatureKey = 'pref_show_thread_feature';
const prefFollowThreadInChannelKey = 'pref_follow_thread_in_channel';

Future<bool> loadShowThreadFeature([PrefsDatabase? prefs]) async {
  final db = prefs ?? appPrefs;
  return (await db.getString(prefShowThreadFeatureKey)) == '1';
}

Future<void> saveShowThreadFeature(bool enabled, [PrefsDatabase? prefs]) async {
  final db = prefs ?? appPrefs;
  await db.setString(prefShowThreadFeatureKey, enabled ? '1' : '0');
}

Future<bool> loadFollowThreadInChannel([PrefsDatabase? prefs]) async {
  final db = prefs ?? appPrefs;
  return (await db.getString(prefFollowThreadInChannelKey)) == '1';
}

Future<void> saveFollowThreadInChannel(
  bool enabled, [
  PrefsDatabase? prefs,
]) async {
  final db = prefs ?? appPrefs;
  await db.setString(prefFollowThreadInChannelKey, enabled ? '1' : '0');
}

final showThreadFeatureProvider =
    StateNotifierProvider<ShowThreadFeatureNotifier, bool>((ref) {
      return ShowThreadFeatureNotifier();
    });

class ShowThreadFeatureNotifier extends StateNotifier<bool> {
  ShowThreadFeatureNotifier() : super(false) {
    _load();
  }

  Future<void> _load() async {
    state = await loadShowThreadFeature();
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await saveShowThreadFeature(enabled);
  }
}

final followThreadInChannelProvider =
    StateNotifierProvider<FollowThreadInChannelNotifier, bool>((ref) {
      return FollowThreadInChannelNotifier();
    });

class FollowThreadInChannelNotifier extends StateNotifier<bool> {
  FollowThreadInChannelNotifier() : super(false) {
    _load();
  }

  Future<void> _load() async {
    state = await loadFollowThreadInChannel();
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await saveFollowThreadInChannel(enabled);
  }
}
