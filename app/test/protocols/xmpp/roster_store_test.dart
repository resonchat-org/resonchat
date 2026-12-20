// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:moxxmpp/moxxmpp.dart' show XmppRosterItem;
import 'package:test/test.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/roster_store.dart';

void main() {
  test('roster commits persist items, version and removals', () async {
    final db = AppDatabase(NativeDatabase.memory());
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
    expect(await db.rosterVersion(), 'v1');
    expect(await db.allRosterEntries(), hasLength(1));

    // Re-publish without the JID: it must be dropped from the cache.
    await XmppRosterStore(db).commitRoster(
      version: 'v2',
      removed: const ['bob@example.org'],
      modified: const [],
      added: const [],
    );
    expect(await db.allRosterEntries(), isEmpty);
    expect(await db.rosterVersion(), 'v2');
  });
}
