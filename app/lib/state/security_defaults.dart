// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_features/chat/location/map_prefs.dart';

/// Startup and onboarding both need to refresh the process-wide settings
/// before an account starts advertising capabilities.
Future<void> refreshSecurityDefaults(GlobalDatabase db) async {
  final policy = await db.preferencesDao.callPolicy().catchError(
    (Object _) => (false, false),
  );
  calls.configure(policy.$1, policy.$2);
  await refreshMapPreviewSettings(db);
}
