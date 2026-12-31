// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/persistence/connection/database_connection.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/global/accounts_dao.dart';
import 'package:resonchat/persistence/global/preferences_dao.dart';
import 'package:resonchat/persistence/global/recent_activity_dao.dart';

export 'package:resonchat/persistence/global/accounts_dao.dart';
export 'package:resonchat/persistence/global/preferences/appearance.dart';
export 'package:resonchat/persistence/global/preferences/media.dart';
export 'package:resonchat/persistence/global/preferences/translation.dart';
export 'package:resonchat/persistence/global/preferences_dao.dart';
export 'package:resonchat/persistence/global/recent_activity_dao.dart';

part 'global_database.g.dart';
part 'lifetime.dart';
part 'tables.dart';

/// Stores account credentials, preferences and recent activity for the application.
@DriftDatabase(tables: [Prefs, AccountRecords])
class GlobalDatabase extends _$GlobalDatabase {
  GlobalDatabase(super.e);

  @override
  int get schemaVersion => globalSchemaVersion;

  @override
  MigrationStrategy get migration =>
      MigrationStrategy(onCreate: (m) => installSchema(this, m.createAll));

  late final accountsDao = AccountsDao(this);
  late final preferencesDao = PreferencesDao(this);
  late final recentActivityDao = RecentActivityDao(this);
}
