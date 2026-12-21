// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/database.dart';

void main() {
  const id = 'alice@example.org';
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.upsertChat(id);
  });
  tearDown(() => db.close());

  test('review isolates the request until explicit acceptance', () async {
    await db.reviewPeer(id);
    await db.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: id,
        sender: id,
        body: 'secret',
        incoming: true,
      ),
    );
    expect(await db.searchMessages('secret').first, isEmpty);
    expect(await db.watchChats().first, isEmpty);
    expect((await db.watchChats(requestsOnly: true).first).single.jid, id);
    final restored = db.watchChats().firstWhere((rows) => rows.isNotEmpty);
    await db.resolveMessageRequest(id, accept: true);
    expect((await restored).single.jid, id);
    expect(await db.searchMessages('secret').first, hasLength(1));
    expect(await db.knownPeer(id), isTrue);
    expect(await db.watchChats(requestsOnly: true).first, isEmpty);
  });

  test('reject removes only a pending chat', () async {
    await db.resolveMessageRequest(id, accept: false);
    expect(await db.getChat(id), isNotNull);
    await db.reviewPeer(id);
    await db.resolveMessageRequest(id, accept: false);
    expect(await db.getChat(id), isNull);
  });
}
