// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Roster persistence bridge: moxxmpp's RosterManager delegates all
// storage to a BaseRosterStateManager, which we back with drift so the
// contact list survives restarts (M1).

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/roster_store.dart';

class DriftRosterStateManager extends BaseRosterStateManager {
  DriftRosterStateManager(this._db) : _roster = XmppRosterStore(_db);

  final AccountDatabase _db;
  final XmppRosterStore _roster;

  @override
  Future<RosterCacheLoadResult> loadRosterCache() async {
    await _db.contactsDao.prepareSync();
    final rows = await _db.contactsDao.allRosterEntries();
    return RosterCacheLoadResult(await _db.contactsDao.rosterVersion(), [
      for (final r in rows)
        XmppRosterItem(
          jid: r.jid,
          name: r.name.isEmpty ? null : r.name,
          subscription: r.subscription,
          ask: r.ask.isEmpty ? null : r.ask,
          groups: r.groups.isEmpty ? const [] : r.groups.split(','),
        ),
    ]);
  }

  @override
  Future<void> handleRosterFetch(RosterRequestResult result) async {
    await super.handleRosterFetch(result);
    // A single push cannot confirm that other contacts are absent.
    if (result.ver == null) await _db.contactsDao.markFetched();
  }

  @override
  Future<void> commitRoster(
    String? version,
    List<String> removed,
    List<XmppRosterItem> modified,
    List<XmppRosterItem> added,
  ) async {
    await _roster.commitRoster(
      version: version,
      removed: removed,
      modified: modified,
      added: added,
    );
  }
}
