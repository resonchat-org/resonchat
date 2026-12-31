// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// Immutable snapshots. Replacing a schedule allocates a new position even
/// when a missed occurrence keeps its original protocol transaction token.
class OutgoingJobs extends Table {
  IntColumn get position => integer().autoIncrement()();
  IntColumn get queuedAt => integer().withDefault(const Constant(0))();
  TextColumn get conversation => text()();
  TextColumn get token => text().withLength(min: 1).unique()();
  TextColumn get body => text()();
  TextColumn get language => text()();
  TextColumn get thread => text()();
  TextColumn get parent => text()();
  TextColumn get replyId => text().nullable()();
  TextColumn get replyAuthor => text().nullable()();
  TextColumn get replyBody => text().nullable()();
  TextColumn get track => text().nullable()();
  BoolColumn get isGroup => boolean()();
  TextColumn get pm => text().nullable()();
  BoolColumn get encrypted => boolean().nullable()();

  /// Protocol recipient binding: the Matrix direct peer or the digest of
  /// the approved XMPP membership, device identities and trust decisions.
  TextColumn get peer => text().nullable()();
  BoolColumn get hasFile => boolean()();
  TextColumn get mime => text().nullable()();
  TextColumn get sticker => text().nullable()();
  IntColumn get scheduledAt => integer().nullable()();
  IntColumn get startAt => integer().nullable()();
  TextColumn get repeatMode => text().nullable()();
  BoolColumn get committed => boolean().withDefault(const Constant(false))();
  BoolColumn get review => boolean()();
}
