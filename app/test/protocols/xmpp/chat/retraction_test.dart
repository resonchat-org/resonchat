// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Retraction (XEP-0424) and correction (XEP-0308) in the store.
//
// Both are "a later instruction about an earlier message", and both are keyed
// on the origin-id rather than the server's stanza id — the same reason
// reactions are. An instruction that arrives before the message it refers to
// is ordinary, not exceptional, and the result must be the same one row either
// way round.

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';

void main() {
  late AccountDatabase db;
  const chat = 'peer@example.org';
  const id = 'origin-id-1';

  late XmppMessageStore service;
  setUp(() {
    db = AccountDatabase(NativeDatabase.memory());
    service = XmppMessageStore(db);
  });
  tearDown(() => db.close());

  Future<Message> store({
    required String stanzaId,
    String body = 'the original text',
    bool incoming = false,
  }) async {
    await db.conversationsDao.upsertChat(chat);
    await service.insertMessage(
      MessagesCompanion.insert(
        chatJid: chat,
        sender: incoming ? 'peer@example.org/x' : 'me',
        stanzaId: Value(stanzaId),
        body: body,
        incoming: incoming,
      ),
    );
    return (await db.messagesDao.watchMessages(chat).first).firstWhere(
      (m) => m.stanzaId == stanzaId,
    );
  }

  group('retraction', () {
    test('retracting sets a timestamp and retains the local body', () async {
      final before = await store(stanzaId: id);
      expect(before.retracted, isFalse);
      expect(before.retractedAt, isNull);
      expect(await service.markRetracted(chat, id), isTrue);
      final after = (await db.messagesDao.watchMessages(chat).first).single;
      expect(after.retracted, isTrue);
      expect(after.retractedAt, isNotNull);
      expect(after.body, before.body);
    });

    test('is idempotent, and a replay does not un-retract', () async {
      await store(stanzaId: id);
      await service.markRetracted(chat, id);
      final firstAt =
          (await db.messagesDao.watchMessages(chat).first).single.retractedAt;

      expect(await service.markRetracted(chat, id), isFalse);
      final row = (await db.messagesDao.watchMessages(chat).first).single;
      expect(row.retracted, isTrue);
      expect(row.retractedAt, firstAt, reason: 'the time must not move');
    });

    for (final target in ['', 'missing']) {
      test('retracting "$target" leaves existing messages unchanged', () async {
        await store(stanzaId: id);
        expect(await service.markRetracted(chat, target), isFalse);
        expect(
          (await db.messagesDao.watchMessages(chat).first).single.retracted,
          isFalse,
        );
      });
    }

    test('one retraction does not touch its neighbours', () async {
      await store(stanzaId: 'a');
      await store(stanzaId: 'b');
      await service.markRetracted(chat, 'a');
      final rows = await db.messagesDao.watchMessages(chat).first;
      expect(rows.firstWhere((m) => m.stanzaId == 'a').retracted, isTrue);
      expect(rows.firstWhere((m) => m.stanzaId == 'b').retracted, isFalse);
    });

    test('a group retraction is addressed by the room stanza-id', () async {
      await db.conversationsDao.upsertChat(chat);
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: chat,
          sender: 'me',
          stanzaId: const Value('origin-id-1'),
          roomStanzaId: const Value('room-stanza-1'),
          body: 'in the room',
          incoming: false,
        ),
      );
      expect(await service.markRetracted(chat, 'room-stanza-1'), isTrue);
      final row = (await db.messagesDao.watchMessages(chat).first).single;
      expect(row.retracted, isTrue);
      expect(row.stanzaId, 'origin-id-1');
      expect(row.retractedBy, isEmpty);
    });

    test(
      'a later moderation notice fills the moderator and the reason',
      () async {
        // A plain retract can land first and mark the row with nobody's name.
        // The moderation that names the moderator still has to be recorded.
        await store(stanzaId: id, incoming: true);
        expect(await service.markRetracted(chat, id), isTrue);
        expect(
          await service.markRetracted(chat, id, by: 'mod', reason: 'spam'),
          isTrue,
        );
        final row = (await db.messagesDao.watchMessages(chat).first).single;
        expect(row.retractedBy, 'mod');
        expect(row.retractedReason, 'spam');
        final at = row.retractedAt;
        expect(
          await service.markRetracted(chat, id, by: 'other', reason: 'nope'),
          isFalse,
        );
        final again = (await db.messagesDao.watchMessages(chat).first).single;
        expect(again.retractedBy, 'mod');
        expect(again.retractedReason, 'spam');
        expect(again.retractedAt, at);
      },
    );

    test('an empty reason is not stored', () async {
      await store(stanzaId: id, incoming: true);
      expect(
        await service.markRetracted(chat, id, by: 'mod', reason: '   '),
        isTrue,
      );
      final row = (await db.messagesDao.watchMessages(chat).first).single;
      expect(row.retractedBy, 'mod');
      expect(row.retractedReason, isEmpty);
    });

    test('a group moderation is addressed by the room stanza-id', () async {
      await db.conversationsDao.upsertChat(chat);
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: chat,
          sender: 'room@example.org/alice',
          stanzaId: const Value('origin-id-9'),
          roomStanzaId: const Value('room-stanza-9'),
          body: 'spam',
          incoming: true,
        ),
      );
      expect(
        await service.markRetracted(
          chat,
          'room-stanza-9',
          by: 'mod',
          reason: 'spam',
        ),
        isTrue,
      );
      final row = (await db.messagesDao.watchMessages(chat).first).single;
      expect(row.stanzaId, 'origin-id-9');
      expect(row.retractedBy, 'mod');
      expect(row.retractedReason, 'spam');
    });
  });

  group('correction', () {
    test('arriving before the original is held, not shown twice', () async {
      // Order is not ours to choose: a correction can legitimately arrive
      // first. Showing the correction as a message of its own would put the
      // same text on screen twice — once stale, once correct.
      await service.applyCorrection(
        chatJid: chat,
        targetId: id,
        body: 'the corrected text',
        encMode: 'OM',
      );
      expect(await db.messagesDao.pendingCorrection(chat, id), isNotNull);
      expect(await db.messagesDao.watchMessages(chat).first, isEmpty);

      await store(stanzaId: id, body: 'the original text');

      final rows = await db.messagesDao.watchMessages(chat).first;
      expect(rows, hasLength(1), reason: 'the correction is not a message');
      expect(rows.single.body, 'the corrected text');
      expect(rows.single.editedAt, isNotNull);
      // Consumed: a held correction that is never dropped would be applied
      // again to some later message with a recycled id.
      expect(await db.messagesDao.pendingCorrection(chat, id), isNull);
    });

    test('a held correction keeps the sender\'s declared track', () async {
      // An archived original carries no EME, so applying it would report "no
      // encryption" for a message the sender told us was encrypted.
      await service.applyCorrection(
        chatJid: chat,
        author: chat,
        targetId: id,
        body: 'the corrected text',
        encMode: 'OM',
      );
      await store(stanzaId: id, body: 'the original text', incoming: true);
      expect(
        (await db.messagesDao.watchMessages(chat).first).single.encMode,
        'OM',
      );
    });

    test('a correction of a known message adds no row', () async {
      final original = await store(stanzaId: id);
      expect(original.editedAt, isNull);
      await service.applyCorrection(
        chatJid: chat,
        targetId: id,
        body: 'first fix',
        encMode: 'OM',
      );
      await service.applyCorrection(
        chatJid: chat,
        targetId: id,
        body: 'second fix',
        encMode: 'OM',
      );
      final rows = await db.messagesDao.watchMessages(chat).first;
      expect(rows, hasLength(1));
      expect(rows.single.body, 'second fix');
      expect(rows.single.editedAt, isNotNull);
    });

    test('a late correction cannot restore a retracted message', () async {
      await store(stanzaId: id);
      await service.markRetracted(chat, id);
      await service.applyCorrection(
        chatJid: chat,
        targetId: id,
        body: 'meant to say this',
        encMode: 'OM',
      );
      final row = (await db.messagesDao.watchMessages(chat).first).single;
      expect(row.retracted, isTrue);
      expect(row.body, 'the original text');
    });

    test('an empty id is ignored', () async {
      await store(stanzaId: id);
      await service.applyCorrection(
        chatJid: chat,
        targetId: '',
        body: 'nowhere',
        encMode: 'OM',
      );
      final rows = await db.messagesDao.watchMessages(chat).first;
      expect(rows.single.body, 'the original text');
    });
  });
}
