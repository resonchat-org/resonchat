// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// App-wide text scale preference (Conversations / monocles font size).
// Applied through MediaQuery.textScaler so every page scales together.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/persistence/prefs_database.dart';

const String prefTextScaleKey = 'pref_text_scale';

const List<double> kTextScaleChoices = <double>[0.85, 1.0, 1.15, 1.3];

double textScaleFromStored(String? raw) {
  final value = double.tryParse(raw ?? '');
  if (value == null) return 1.0;
  for (final choice in kTextScaleChoices) {
    if ((choice - value).abs() < 0.001) return choice;
  }
  return 1.0;
}

final textScaleProvider = StateNotifierProvider<TextScaleNotifier, double>((
  ref,
) {
  return TextScaleNotifier();
});

class TextScaleNotifier extends StateNotifier<double> {
  TextScaleNotifier() : super(1.0) {
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await appPrefs.getString(prefTextScaleKey);
      state = textScaleFromStored(raw);
    } catch (_) {}
  }

  Future<void> setScale(double scale) async {
    final normalized = textScaleFromStored('$scale');
    state = normalized;
    await appPrefs.setString(prefTextScaleKey, '$normalized');
  }
}
