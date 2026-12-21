// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/prefs_database.dart';

/// Meta key for the user's language override.
///
/// Empty / absent means follow the device locale (English unless Chinese).
const prefLocaleKey = 'pref_locale';

/// A missing or unsupported preference follows the device language.
Locale? localeFromPref(String? raw) {
  final language = raw?.split(RegExp('[-_]')).first.toLowerCase();
  return AppLocalizations.supportedLocales
      .where((locale) => locale.languageCode == language)
      .firstOrNull;
}

Locale resolveAppLocale(Locale? device) =>
    localeFromPref(device?.languageCode) ?? const Locale('en');

/// Explicit locale override, or null to follow the platform.
final localeOverrideProvider =
    StateNotifierProvider<LocaleOverrideNotifier, Locale?>((ref) {
      return LocaleOverrideNotifier();
    });

class LocaleOverrideNotifier extends StateNotifier<Locale?> {
  LocaleOverrideNotifier() : super(null) {
    _load();
  }

  Future<void> _load() async {
    final raw = await appPrefs.getString(prefLocaleKey);
    state = localeFromPref(raw);
  }

  Future<void> setOverride(Locale? locale) async {
    state = localeFromPref(locale?.languageCode);
    final value = state?.languageCode ?? '';
    if (value.isEmpty) {
      await appPrefs.remove(prefLocaleKey);
    } else {
      await appPrefs.setString(prefLocaleKey, value);
    }
  }
}
