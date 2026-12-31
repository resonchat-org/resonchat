// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'account_database.dart';

/// Opens the per-account DB (`resonchat_<accountId>.sqlite3`).
///
/// Shared prefs live in `GlobalDatabase` / `resonchat.sqlite3`, not here.
Future<AccountDatabase> openAccountDatabase({required String accountId}) async {
  final executor = await openAccountDatabaseConnection(accountId);
  return AccountDatabase(executor);
}
