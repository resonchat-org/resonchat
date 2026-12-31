// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/security/vault.dart';

void main() {
  const alice = StoredAccount(
    id: 'a',
    config: XmppConfig('alice@example.org', 'first', null),
  );
  const bob = StoredAccount(
    id: 'b',
    config: XmppConfig('bob@example.org', 'second', null),
  );
  late AccountsDao store;
  setUp(() {
    installGlobalDatabase(GlobalDatabase(NativeDatabase.memory()));
    addTearDown(closeGlobalDatabase);
    store = globalDatabase.accountsDao;
  });

  test('locked account mutations are rejected', () async {
    await store.saveAll([alice]);
    await Vault.instance.change(next: 'abcd');
    await Vault.instance.lock();
    await expectLater(store.upsert(bob), throwsStateError);
    expect(await Vault.instance.unlock('abcd'), isTrue);
    expect((await store.loadAll()).single.id, 'a');
    await Vault.instance.change(current: 'abcd');
  });

  test('stored account identity includes the protocol', () {
    const full = StoredAccount(
      id: 'a',
      config: XmppConfig('alice@example.org/Phone', 'first', null),
    );
    final loaded = StoredAccount.fromJson(full.toJson());
    expect(loaded.identity, (ProtocolId.xmpp, 'alice@example.org'));
    expect(loaded.id, 'a');
    expect((loaded.config as XmppConfig).jid, 'alice@example.org/Phone');
    expect(
      () => StoredAccount.fromJson({...alice.toJson(), 'protocol': 'other'}),
      throwsArgumentError,
    );
  });

  test('concurrent additions preserve both accounts', () async {
    await Future.wait([store.upsert(alice), store.upsert(bob)]);
    expect(
      (await store.loadAll()).map((a) => a.id),
      unorderedEquals(['a', 'b']),
    );
  });

  test(
    'relogin updates credentials without changing the database identity',
    () async {
      await store.upsert(
        alice.copyWith(
          config: const XmppConfig(
            'alice@example.org',
            'first',
            'old.example.org',
          ),
        ),
      );
      await store.upsert(
        const StoredAccount(
          id: 'new',
          config: XmppConfig('ALICE@example.org/tablet', 'new', null),
        ),
      );
      final saved = (await store.loadAll()).single;
      expect(saved.id, alice.id);
      expect((saved.config as XmppConfig).password, 'new');
      expect((saved.config as XmppConfig).host, isNull);
    },
  );

  test('an existing id takes ownership of an already stored JID', () async {
    for (final accounts in [
      [alice, bob],
      [bob, alice],
    ]) {
      await store.saveAll(accounts);
      await store.upsert(bob.copyWith(id: alice.id));
      final saved = (await store.loadAll()).single;
      expect(
        (saved.id, saved.userId, (saved.config as XmppConfig).password),
        (alice.id, bob.userId, (bob.config as XmppConfig).password),
      );
    }
  });

  test(
    'duplicate ids cannot displace accounts or reserve unrelated JIDs',
    () async {
      await store.saveAll([alice, bob.copyWith(id: alice.id), bob]);
      expect((await store.loadAll()).map((a) => (a.id, a.userId)), [
        (alice.id, alice.userId),
        (bob.id, bob.userId),
      ]);
    },
  );

  test(
    'failed and partial reads cannot overwrite stored credentials',
    () async {
      await store.saveAll([alice, bob]);
      await globalDatabase.customStatement(
        "UPDATE account_records SET config='broken' WHERE account_id='a'",
      );
      expect((await store.loadAll()).single.id, 'b');
      expect(store.lastLoadError, isNotNull);
      await expectLater(store.upsert(alice), throwsFormatException);
      await store.remove('b');
      expect(
        (await globalDatabase.select(globalDatabase.accountRecords).getSingle())
            .config,
        'broken',
      );
    },
  );
}
