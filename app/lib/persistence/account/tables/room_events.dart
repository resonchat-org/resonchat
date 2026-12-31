// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// Sequence preserves stanza order when the server timestamps match.
class RoomEvents extends Table {
  IntColumn get sequence => integer().autoIncrement()();
  TextColumn get room => text()();
  IntColumn get stamp => integer()();
  TextColumn get kind => textEnum<RoomActivityKind>()();
  TextColumn get name => text()();
  TextColumn get value => text()();
}
