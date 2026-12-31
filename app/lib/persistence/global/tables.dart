// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of 'global_database.dart';

/// Key/value store for app-wide prefs (not account-scoped).
class Prefs extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

class AccountRecords extends Table {
  IntColumn get position => integer().autoIncrement()();
  TextColumn get accountId => text().unique()();
  TextColumn get protocol => text()();
  TextColumn get userId => text()();
  TextColumn get config => text()();
  BoolColumn get enabled => boolean()();
  TextColumn get displayName => text()();
  @override
  List<Set<Column>> get uniqueKeys => [
    {protocol, userId},
  ];
}
