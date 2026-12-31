// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Gajim `omemo_blind_trust`: when on, new devices default to Blind Trust;
// when off, they default to Undecided (not encrypted to until the user picks).

import 'package:resonchat/persistence/global/global_database.dart';

const prefOmemoBlindTrustKey = 'pref_omemo_blind_trust';

/// Default **on**, matching Gajim's account setting default.
Future<bool> loadOmemoBlindTrust([GlobalDatabase? prefs]) async {
  final db = prefs ?? globalDatabase;
  final raw = await db.preferencesDao.getString(prefOmemoBlindTrustKey);
  if (raw == null) return true;
  return raw == '1';
}

Future<void> saveOmemoBlindTrust(bool enabled, [GlobalDatabase? prefs]) async {
  final db = prefs ?? globalDatabase;
  await db.preferencesDao.setString(
    prefOmemoBlindTrustKey,
    enabled ? '1' : '0',
  );
}
