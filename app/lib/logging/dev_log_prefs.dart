// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whether developer log mode is on. Separate from `dev_log_io.dart` because
// the web stub shares it and the settings page reads it on every platform.

import 'package:resonchat/persistence/global/global_database.dart';

const devLogEnabledKey = 'pref_dev_log_enabled';

/// Default off: this writes identifiers and message-flow detail to a file the
/// user can hand to someone else.
Future<bool> loadDevLogEnabled([GlobalDatabase? prefs]) async =>
    (await (prefs ?? globalDatabase).preferencesDao.getString(
      devLogEnabledKey,
    )) ==
    '1';

Future<void> saveDevLogEnabled(bool enabled, [GlobalDatabase? prefs]) =>
    (prefs ?? globalDatabase).preferencesDao.setString(
      devLogEnabledKey,
      enabled ? '1' : '0',
    );
