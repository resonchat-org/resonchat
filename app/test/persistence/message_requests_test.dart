// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/account/account_database.dart';

void main() {
  const id = 'alice@example.org';
  late AccountDatabase db;
  setUp(() async {
    db = AccountDatabase(NativeDatabase.memory());
    await db.conversationsDao.upsertChat(id);
  });
  tearDown(() => db.close());

  test('review isolates the request until explicit acceptance', () async {
    await db.conversationsDao.reviewPeer(id);
    await db.messagesDao.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: id,
        sender: id,
        body: 'secret',
        incoming: true,
      ),
    );
    expect(await db.messagesDao.searchMessages('secret').first, isEmpty);
    expect(await db.conversationsDao.watchChats().first, isEmpty);
    expect(
      (await db.conversationsDao.watchChats(requestsOnly: true).first)
          .single
          .jid,
      id,
    );
    final restored = db.conversationsDao.watchChats().firstWhere(
      (rows) => rows.isNotEmpty,
    );
    await db.conversationsDao.resolveMessageRequest(id, accept: true);
    expect((await restored).single.jid, id);
    expect(await db.messagesDao.searchMessages('secret').first, hasLength(1));
    expect(await db.conversationsDao.knownPeer(id), isTrue);
    expect(
      await db.conversationsDao.watchChats(requestsOnly: true).first,
      isEmpty,
    );
  });

  test('reject removes only a pending chat', () async {
    await db.conversationsDao.resolveMessageRequest(id, accept: false);
    expect(await db.conversationsDao.getChat(id), isNotNull);
    await db.conversationsDao.reviewPeer(id);
    await db.conversationsDao.resolveMessageRequest(id, accept: false);
    expect(await db.conversationsDao.getChat(id), isNull);
  });
}
