// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Roster persistence bridge: moxxmpp's RosterManager delegates all
// storage to a BaseRosterStateManager, which we back with drift so the
// contact list survives restarts (M1).

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/roster_store.dart';

class DriftRosterStateManager extends BaseRosterStateManager {
  DriftRosterStateManager(this._db) : _roster = XmppRosterStore(_db);

  final AppDatabase _db;
  final XmppRosterStore _roster;

  @override
  Future<RosterCacheLoadResult> loadRosterCache() async {
    // Ignore partial pushes received after eviction until a full roster
    // has been requested on a fresh session.
    if (await _db.metaValue('roster_evicted') != null) {
      await _db.transaction(() async {
        await _db.delete(_db.rosterEntries).go();
        await _db.deleteMetaValue('roster_version');
        await _db.deleteMetaValue('roster_fetched');
        await _db.deleteMetaValue('roster_evicted');
      });
    }
    final rows = await _db.allRosterEntries();
    return RosterCacheLoadResult(await _db.rosterVersion(), [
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
    if (result.ver == null) await _db.setMetaValue('roster_fetched', '1');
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
