// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:moxxmpp/moxxmpp.dart'
    show RosterPushResult, RosterRequestResult, XmppRosterItem;
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/protocols/xmpp/roster/roster_state.dart';
import 'package:resonchat/protocols/xmpp/roster_store.dart';

void main() {
  test(
    'roster approvals resolve only the matching pending direction',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const states = ['none', 'both', 'to', 'from'];
      for (final state in states) {
        await db.contactsDao.addIncomingRequest('$state@example.org');
        await db.contactsDao.addOutgoingRequest('$state@example.org');
      }
      await DriftRosterStateManager(db).commitRoster('v1', [], [], [
        for (final state in states)
          XmppRosterItem(jid: '$state@example.org', subscription: state),
      ]);
      final pending = await db.contactsDao.watchSubscriptionRequests().first;
      expect(
        pending.map((r) => (r.jid, r.outgoing)),
        unorderedEquals([
          ('none@example.org', true),
          ('none@example.org', false),
          ('to@example.org', false),
          ('from@example.org', true),
        ]),
      );
    },
  );

  test('complete unversioned response replaces a versioned roster before returning', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final manager = DriftRosterStateManager(db)..register((_) {});
    const old = XmppRosterItem(jid: 'old@example.org', subscription: 'both');
    await manager.handleRosterFetch(RosterRequestResult([old], 'v1'));
    expect(await db.contactsDao.rosterVersion(), 'v1');
    await manager.handleRosterFetch(RosterRequestResult([], null));
    expect(await db.contactsDao.allRosterEntries(), isEmpty);
    expect(await db.contactsDao.rosterVersion(), isNull);
    expect(await db.contactsDao.watchRosterReady().first, isTrue);
  });

  test('only a complete roster can confirm a missing contact', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final manager = DriftRosterStateManager(db)..register((_) {});
    expect(await db.contactsDao.watchRosterReady().first, isFalse);
    await manager.handleRosterFetch(RosterRequestResult([], null));
    expect(await db.contactsDao.watchRosterReady().first, isTrue);

    await CacheGroup.roster.evict(db, 1);
    await manager.handleRosterPush(
      RosterPushResult(
        const XmppRosterItem(jid: 'bob@example.org', subscription: 'both'),
        'partial',
      ),
    );
    expect(await db.contactsDao.watchRosterReady().first, isFalse);
    await DriftRosterStateManager(db).loadRosterCache();
    expect(await db.contactsDao.watchRosterReady().first, isFalse);
  });

  test('a grouped contact survives loading the roster on reconnect', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const contact = XmppRosterItem(
      jid: 'bob@example.org',
      subscription: 'both',
      groups: ['Friends', 'Work'],
    );
    await DriftRosterStateManager(db).commitRoster('v1', [], [], [contact]);

    final cached = await DriftRosterStateManager(db).loadRosterCache();
    expect(cached.version, 'v1');
    expect(cached.roster, [contact]);
    expect(await db.contactsDao.watchRosterReady().first, isTrue);
  });

  test('roster commits persist items, version and removals', () async {
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await XmppRosterStore(db).commitRoster(
      version: 'v1',
      removed: const [],
      modified: const [],
      added: const [
        XmppRosterItem(
          jid: 'bob@example.org',
          name: 'Bob',
          subscription: 'both',
        ),
      ],
    );
    expect(await db.contactsDao.rosterVersion(), 'v1');
    expect(await db.contactsDao.allRosterEntries(), hasLength(1));

    // Re-publish without the JID: it must be dropped from the cache.
    await XmppRosterStore(db).commitRoster(
      version: 'v2',
      removed: const ['bob@example.org'],
      modified: const [],
      added: const [],
    );
    expect(await db.contactsDao.allRosterEntries(), isEmpty);
    expect(await db.contactsDao.rosterVersion(), 'v2');
  });
}
