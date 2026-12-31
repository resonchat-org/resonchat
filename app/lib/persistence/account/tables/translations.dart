// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// Per-conversation auto-translate target. One language; a missing row is off.
///
/// The send replaces the body with a translation into [lang]. The typed
/// original is stored separately and is not put on the stanza.
class ChatTranslateSettings extends Table {
  TextColumn get chatJid => text()();

  /// ISO 639 primary tag (`en`, `zh`).
  TextColumn get lang => text()();

  @override
  Set<Column> get primaryKey => {chatJid};
}

/// XEP-0171 translations received on a message, one row per language.
///
/// Keyed by the stored stanza id (origin-id when the sender published one),
/// the same address reactions use, so the row does not depend on the local
/// message id. Peertrans winners are also written here under the **parent**
/// stanza id (see [PeerTransCandidates]).
class MessageTranslations extends Table {
  TextColumn get chatJid => text()();
  TextColumn get stanzaId => text()();
  TextColumn get lang => text()();
  TextColumn get body => text()();
  TextColumn get sourceLang => text().withDefault(const Constant(''))();
  TextColumn get engine => text().withDefault(const Constant(''))();

  /// Peertrans provider nick (MUC) or localpart; empty for Direct / local-original.
  TextColumn get by => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {chatJid, stanzaId, lang};
}

/// One peertrans candidate before display-winner selection (`docs/src/content/docs/reference/protocols/peertrans.mdx`).
class PeerTransCandidates extends Table {
  TextColumn get chatJid => text()();

  /// Parent message id (MUC stanza-id or origin-id), i.e. `reply/@id`.
  TextColumn get parentId => text()();

  TextColumn get lang => text()();
  TextColumn get body => text()();
  IntColumn get priority => integer()();

  /// Bare sender JID (or MUC nick when real JID unknown).
  TextColumn get sender => text()();

  /// Stable id of the peertrans stanza (origin-id preferred).
  TextColumn get supplementId => text()();

  DateTimeColumn get timestamp => dateTime()();

  @override
  Set<Column> get primaryKey => {chatJid, supplementId, lang};
}

/// Peertrans that arrived before its parent message was stored.
class PendingPeerTrans extends Table {
  TextColumn get chatJid => text()();
  TextColumn get parentId => text()();
  TextColumn get lang => text()();
  TextColumn get body => text()();
  IntColumn get priority => integer()();
  TextColumn get sender => text()();
  TextColumn get supplementId => text()();
  DateTimeColumn get timestamp => dateTime()();

  @override
  Set<Column> get primaryKey => {chatJid, supplementId, lang};
}
