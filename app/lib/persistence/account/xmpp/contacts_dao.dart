// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';

import 'package:resonchat/persistence/account/account_database.dart';

class ContactsDao extends DatabaseAccessor<AccountDatabase> {
  ContactsDao(super.db);

  Future<void> markFetched() =>
      attachedDatabase.metadataDao.setMetaValue('roster_fetched', '1');

  Future<void> prepareSync() async {
    // Ignore partial pushes received after eviction until a full roster
    // has been requested on a fresh session.
    if (await attachedDatabase.metadataDao.metaValue('roster_evicted') !=
        null) {
      await transaction(() async {
        await delete(attachedDatabase.rosterEntries).go();
        await attachedDatabase.metadataDao.deleteMetaValue('roster_version');
        await attachedDatabase.metadataDao.deleteMetaValue('roster_fetched');
        await attachedDatabase.metadataDao.deleteMetaValue('roster_evicted');
      });
    }
  }

  Future<List<RosterEntry>> allRosterEntries() =>
      (select(attachedDatabase.rosterEntries)).get();

  /// Live roster for the Contacts tab (RFC 6121 pushes land in [commitRosterRows]).
  /// A contact becomes a room as soon as discovery resolves its address.
  /// Both tables must invalidate this stream, even without a roster push.
  Stream<List<RosterEntry>> watchContacts() {
    final query =
        select(attachedDatabase.rosterEntries).join([
          leftOuterJoin(
            attachedDatabase.chats,
            attachedDatabase.chats.jid.equalsExp(
              attachedDatabase.rosterEntries.jid,
            ),
            useColumns: false,
          ),
        ])..where(
          attachedDatabase.chats.jid.isNull() |
              attachedDatabase.chats.isGroup.equals(false),
        );
    return query.watch().map(
      (rows) => [
        for (final row in rows) row.readTable(attachedDatabase.rosterEntries),
      ],
    );
  }

  /// One contact's subscription state, for the "will this be delivered?"
  /// hint.
  Future<RosterEntry?> rosterEntry(String jid) => (select(
    attachedDatabase.rosterEntries,
  )..where((r) => r.jid.equals(jid))).getSingleOrNull();

  Future<bool> allMutual(Iterable<String> contacts) async {
    final peers = contacts.toSet().toList();
    final roster = attachedDatabase.rosterEntries;
    for (var i = 0; i < peers.length; i += 500) {
      final batch = peers.skip(i).take(500).toList();
      final rows =
          await (selectOnly(roster)
                ..addColumns([roster.jid])
                ..where(
                  roster.jid.isIn(batch) & roster.subscription.equals('both'),
                ))
              .get();
      if (rows.length != batch.length) return false;
    }
    return true;
  }

  Future<String?> rosterVersion() async {
    final row = await (select(
      attachedDatabase.meta,
    )..where((m) => m.key.equals('roster_version'))).getSingleOrNull();
    return row?.value;
  }

  /// A cached version also covers unchanged rosters from earlier releases.
  /// Servers without versioning can return a complete but empty roster.
  Stream<bool> watchRosterReady() {
    const keys = ['roster_version', 'roster_fetched', 'roster_evicted'];
    return (select(attachedDatabase.meta)..where((m) => m.key.isIn(keys)))
        .watch()
        .map(
          (rows) =>
              rows.isNotEmpty && !rows.any((r) => r.key == 'roster_evicted'),
        )
        .distinct();
  }

  /// Applies one roster commit atomically (companions already mapped).
  Future<void> commitRosterRows({
    required String? version,
    required List<String> removed,
    required List<RosterEntriesCompanion> upserts,
  }) async {
    await transaction(() async {
      if (removed.isNotEmpty) {
        await (delete(
          attachedDatabase.rosterEntries,
        )..where((r) => r.jid.isIn(removed))).go();
      }
      if (upserts.isNotEmpty) attachedDatabase.onCacheWrite?.call();
      for (final row in upserts) {
        await into(attachedDatabase.rosterEntries).insertOnConflictUpdate(row);
      }
      if (upserts.isNotEmpty) await resolveGrantedSubscriptions();
      if (version == null) {
        if (await rosterVersion() != null) {
          await attachedDatabase.metadataDao.setMetaValue(
            'roster_fetched',
            '1',
          );
          await attachedDatabase.metadataDao.deleteMetaValue('roster_version');
        }
      } else {
        await into(attachedDatabase.meta).insertOnConflictUpdate(
          MetaCompanion(
            key: const Value('roster_version'),
            value: Value(version),
          ),
        );
      }
    });
  }

  /// Approvals may arrive on a different device or while this one is offline.
  /// Keep requests in the opposite direction when only one side was granted.
  Future<void> resolveGrantedSubscriptions() async {
    final roster = attachedDatabase.rosterEntries;
    final requests = attachedDatabase.subscriptionRequests;
    final granted = selectOnly(roster)
      ..addColumns([roster.jid])
      ..where(
        roster.jid.equalsExp(requests.jid) &
            (roster.subscription.equals('both') |
                (requests.outgoing & roster.subscription.equals('to')) |
                (requests.outgoing.not() & roster.subscription.equals('from'))),
      );
    await (delete(requests)..where((_) => existsQuery(granted))).go();
  }

  /// Every pending subscription request, newest first.
  Stream<List<SubscriptionRequest>> watchSubscriptionRequests() => (select(
    attachedDatabase.subscriptionRequests,
  )..orderBy([(r) => OrderingTerm.desc(r.askedAt)])).watch();

  /// Records that [jid] asked to subscribe.
  ///
  /// Idempotent: the server re-sends the request, and a second row would show
  /// the user two requests from the same person to decide on.
  Future<void> addIncomingRequest(String jid) async {
    await into(attachedDatabase.subscriptionRequests).insert(
      SubscriptionRequestsCompanion.insert(jid: jid),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// Records that we asked [jid] to let us see their presence.
  Future<void> addOutgoingRequest(String jid) async {
    await into(attachedDatabase.subscriptionRequests).insert(
      SubscriptionRequestsCompanion.insert(
        jid: jid,
        outgoing: const Value(true),
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// Records that [jid]'s request was answered, in either direction.
  Future<void> resolveRequest(String jid, {required bool outgoing}) async {
    await (delete(
      attachedDatabase.subscriptionRequests,
    )..where((r) => r.jid.equals(jid) & r.outgoing.equals(outgoing))).go();
  }

  /// True when [jid] has asked to subscribe to us (Conversations
  /// `Contact.Options.PENDING_SUBSCRIPTION_REQUEST`).
  Future<bool> hasIncomingSubscriptionRequest(String jid) async {
    final row =
        await (select(attachedDatabase.subscriptionRequests)
              ..where((r) => r.jid.equals(jid) & r.outgoing.equals(false)))
            .getSingleOrNull();
    return row != null;
  }

  /// The JIDs currently blocked (XEP-0191).
  Future<Set<String>> blockedJids() async => (await select(
    attachedDatabase.blockedContacts,
  ).get()).map((b) => b.jid).toSet();

  /// True when [jid] is blocked.
  Future<bool> isBlocked(String jid) async =>
      (await (select(
        attachedDatabase.blockedContacts,
      )..where((b) => b.jid.equals(jid))).getSingleOrNull()) !=
      null;

  /// Records that [jid] is blocked.
  ///
  /// Idempotent. The server pushes the whole block list on every change, so a
  /// duplicate entry is ordinary — and it arrives on the inbound path, where a
  /// thrown constraint violation would take the push handler down with it.
  Future<void> addBlocked(String jid) async {
    await into(attachedDatabase.blockedContacts).insert(
      BlockedContactsCompanion.insert(jid: jid),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// Records that [jid] is no longer blocked.
  Future<void> removeBlocked(String jid) async {
    await (delete(
      attachedDatabase.blockedContacts,
    )..where((b) => b.jid.equals(jid))).go();
  }

  /// Own RFC 6121 `<show/>` preference (`online` / `chat` / `away` / `xa` / `dnd`).
  Future<String> ownPresenceShowWire() async =>
      (await attachedDatabase.metadataDao.metaValue('pref_presence_show')) ??
      'chat';

  Future<void> setOwnPresenceShowWire(String show) =>
      attachedDatabase.metadataDao.setMetaValue('pref_presence_show', show);
}
