// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:test/test.dart';

void main() {
  const alice = StoredAccount(
    id: 'a',
    jid: 'alice@example.org',
    password: 'first',
  );
  const bob = StoredAccount(
    id: 'b',
    jid: 'bob@example.org',
    password: 'second',
  );
  late AccountStore store;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    store = AccountStore();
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
      await store.upsert(alice.copyWith(host: 'old.example.org'));
      await store.upsert(
        const StoredAccount(
          id: 'new',
          jid: 'ALICE@example.org/tablet',
          password: 'new',
        ),
      );
      final saved = (await store.loadAll()).single;
      expect(saved.id, alice.id);
      expect(saved.password, 'new');
      expect(saved.host, isNull);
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
        (saved.id, saved.jid, saved.password),
        (alice.id, bob.jid, bob.password),
      );
    }
  });

  test(
    'duplicate ids cannot displace accounts or reserve unrelated JIDs',
    () async {
      await store.saveAll([alice, bob.copyWith(id: alice.id), bob]);
      expect((await store.loadAll()).map((a) => (a.id, a.jid)), [
        (alice.id, alice.jid),
        (bob.id, bob.jid),
      ]);
    },
  );

  test(
    'failed and partial reads cannot overwrite stored credentials',
    () async {
      const key = 'resonchat.accounts.v1';
      for (final raw in [
        'broken',
        '',
        '[{}]',
        jsonEncode([alice.toJson(), {}]),
      ]) {
        FlutterSecureStorage.setMockInitialValues({key: raw});
        await expectLater(store.upsert(bob), throwsStateError);
        await expectLater(store.remove('a'), throwsStateError);
        expect(await const FlutterSecureStorage().read(key: key), raw);
      }
    },
  );
}
