// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

void main() {
  test(
    'only unblocked subscribers may request app information after opt-in',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final xmpp = XmppService(accountDb: db);
      await db.contactsDao.commitRosterRows(
        version: null,
        removed: [],
        upserts: [
          for (final state in ['none', 'from', 'to', 'both'])
            RosterEntriesCompanion.insert(
              jid: '$state@test',
              subscription: Value(state),
            ),
        ],
      );
      expect(await xmpp.canShareAppInfo('both@test'), isFalse);
      await xmpp.setShareAppInfo(true);
      for (final state in ['none', 'to', 'stranger']) {
        expect(await xmpp.canShareAppInfo('$state@test'), isFalse);
      }
      expect(await xmpp.canShareAppInfo('from@test'), isTrue);
      expect(await xmpp.canShareAppInfo('both@test'), isTrue);
      xmpp.blockedJids = {'both@test'};
      expect(await xmpp.canShareAppInfo('both@test'), isFalse);
      await xmpp.setShareAppInfo(false);
      expect(await xmpp.canShareAppInfo('from@test'), isFalse);
    },
  );
}
