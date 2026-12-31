// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// Roster cache + RFC 6121 version, persisted for roster versioning.
class RosterEntries extends Table {
  TextColumn get jid => text()();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get subscription => text().withDefault(const Constant('none'))();
  TextColumn get ask => text().withDefault(const Constant(''))();
  TextColumn get groups => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {jid};
}

/// One JID the user has blocked (XEP-0191).
///
/// Blocked on the server, so it is a *push* list rather than a local flag:
/// another of our own devices blocking someone has to take effect here too, and
/// a local flag would give the user the protection on one device and not the
/// other.
///
/// The server enforces nothing on our behalf — it still routes messages. What
/// blocking buys is that *we* stop acting as a reader and a signer for them,
/// which is the part that actually matters for a messenger.
class BlockedContacts extends Table {
  TextColumn get jid => text()();
  DateTimeColumn get blockedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {jid};
}

/// A subscription request awaiting a decision.
///
/// Both directions in one table, distinguished by [outgoing]: "somebody wants
/// to see my presence" and "I am waiting for somebody to let me see theirs" are
/// the same kind of row with opposite answers, and keeping them together means
/// the list screen can show both without two queries that might disagree.
class SubscriptionRequests extends Table {
  TextColumn get jid => text()();

  /// False for a request from somebody, true for one we sent.
  BoolColumn get outgoing => boolean().withDefault(const Constant(false))();

  DateTimeColumn get askedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {jid, outgoing};
}

/// A MUC invitation awaiting accept / decline (XEP-0045 / XEP-0249).
///
/// Separate from [SubscriptionRequests]: a room invite is not a presence
/// subscription, and the pending-requests screen needs both lists without
/// overloading one row type.
class RoomInvitations extends Table {
  /// Bare room JID.
  TextColumn get roomJid => text()();

  /// Inviter bare JID when known.
  TextColumn get fromJid => text().withDefault(const Constant(''))();

  TextColumn get password => text().withDefault(const Constant(''))();
  TextColumn get reason => text().withDefault(const Constant(''))();

  DateTimeColumn get invitedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {roomJid};
}
