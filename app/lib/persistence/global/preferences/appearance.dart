// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/persistence/global/global_database.dart';

const prefAccentKey = 'pref_accent_color';
const prefThemeModeKey = 'pref_theme_mode';
const prefChatWallpaperKey = 'chat_wallpaper';
const String prefTextScaleKey = 'pref_text_scale';
const String prefChatSwipeActionKey = 'pref_chat_swipe_action';
const prefLocaleKey = 'pref_locale';

extension AppearanceSettings on PreferencesDao {
  Future<String?> accent() => getString(prefAccentKey);
  Future<void> setAccent(String value) => setString(prefAccentKey, value);
  Future<String?> themeMode() => getString(prefThemeModeKey);
  Future<void> setThemeMode(String value) => setString(prefThemeModeKey, value);
  Future<String?> textScale() => getString(prefTextScaleKey);
  Future<void> setTextScale(String value) => setString(prefTextScaleKey, value);
  Future<String?> chatSwipeAction() => getString(prefChatSwipeActionKey);
  Future<void> setChatSwipeAction(String value) =>
      setString(prefChatSwipeActionKey, value);
  Future<String?> locale() => getString(prefLocaleKey);
  Future<void> setLocale(String value) => setString(prefLocaleKey, value);
  Future<void> clearLocale() => remove(prefLocaleKey);
}
