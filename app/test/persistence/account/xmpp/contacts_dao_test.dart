// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';

void main() {
  test(
    'mutual subscriptions cover every distinct recipient across batches',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final ids = [for (var i = 0; i < 502; i++) '$i@example.org'];
      await db.batch(
        (batch) => batch.insertAll(db.rosterEntries, [
          for (final jid in ids)
            RosterEntriesCompanion.insert(
              jid: jid,
              subscription: const Value('both'),
            ),
          RosterEntriesCompanion.insert(
            jid: 'pending',
            subscription: const Value('to'),
          ),
        ]),
      );
      expect(await db.contactsDao.allMutual([...ids, ids.first]), isTrue);
      expect(await db.contactsDao.allMutual([...ids, 'pending']), isFalse);
      expect(await db.contactsDao.allMutual([...ids, 'absent']), isFalse);
    },
  );
}
