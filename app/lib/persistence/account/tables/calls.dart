// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

class CallRecords extends Table {
  TextColumn get room => text()();
  TextColumn get id => text().withLength(min: 1)();
  IntColumn get started => integer()();
  BoolColumn get incoming => boolean()();
  BoolColumn get video => boolean()();
  TextColumn get reason => textEnum<CallEndReason>().nullable()();
  IntColumn get duration => integer().nullable()();

  @override
  Set<Column> get primaryKey => {room, id};
}
