// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Drafts and pinned messages.
//
// Both are small features with one shared hazard: they are keyed on something
// that can be empty, and an empty key silently collapses into a shared one. A
// draft saved under '' is a draft for every conversation; a pin on a message
// with no addressable id pins nothing and can never be unpinned.

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';

void main() {
  late AccountDatabase db;

  setUp(() => db = AccountDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  group('drafts', () {
    test('preserves multiline text exactly within one conversation', () async {
      const text = '  first\nsecond  \n\nlast ';
      await db.draftsDao.setDraft('a@example.org', text);
      expect(await db.draftsDao.draft('a@example.org'), text);
      expect(await db.draftsDao.draft('b@example.org'), isNull);
    });

    for (final value in [null, '', '  \n ']) {
      test(
        'clearing with ${value == null ? "null" : "${value.length} blank characters"} removes the row',
        () async {
          await db.draftsDao.setDraft('a@example.org', 'something');
          await db.draftsDao.setDraft('a@example.org', value);
          expect(await db.metadataDao.metaValue('draft:a@example.org'), isNull);
        },
      );
    }

    test('send completion only clears the submitted draft', () async {
      const chat = '!room:example.org';
      await db.draftsDao.setDraft(chat, 'next');
      await db.draftsDao.clearSentDraft(chat, 'previous');
      expect(await db.draftsDao.draft(chat), 'next');
      await db.draftsDao.clearSentDraft(chat, 'next');
      expect(await db.draftsDao.draft(chat), isNull);
    });

    test('cancelling before handoff leaves the latest draft intact', () async {
      const chat = 'a@example.org';
      await db.draftsDao.setDraft(chat, 'submitted');
      final finish = db.draftsDao.beginDraftHandoff(chat);
      final reopened = db.draftsDao.draft(chat);
      await db.draftsDao.setDraft(chat, 'next');
      finish();
      expect(await reopened, 'next');
    });

    test(
      'a later submission finishing first cannot release an older draft',
      () async {
        const chat = 'a@example.org';
        await db.draftsDao.setDraft(chat, 'first');
        final first = db.draftsDao.beginDraftHandoff(chat);
        final second = db.draftsDao.beginDraftHandoff(chat);
        second();
        final reopened = db.draftsDao.draft(chat);
        await db.draftsDao.clearSentDraft(chat, 'first');
        first();
        expect(await reopened, isNull);
      },
    );

    test('a missing chat cannot acquire a shared draft', () async {
      await db.draftsDao.setDraft('', 'wrong chat');
      await db.draftsDao.setXmppDraft('', 'private', route: 'route');
      expect(await db.metadataDao.metaValue('draft:'), isNull);
      expect(await db.draftsDao.draft(''), isNull);
      expect(await db.draftsDao.xmppDraft(''), isNull);
    });

    test(
      'XMPP draft handoff and late cancellation respect both audiences',
      () async {
        const chat = 'room@example.org';
        const route = 'stable-occupant';
        await db.draftsDao.setXmppDraft(chat, 'private', route: route);
        expect(await db.draftsDao.draft('$chat/pm'), isNull);
        final finish = db.draftsDao.beginDraftHandoff(chat);
        final reopened = db.draftsDao.xmppDraft(chat);
        await db.draftsDao.clearSentDraft(chat, 'private', route: route);
        await db.draftsDao.setXmppDraft(chat, 'public');
        await db.draftsDao.restoreUnsentDraft(chat, 'private', route: route);
        finish();
        expect(await reopened, (text: 'public', route: null));
        await db.draftsDao.setXmppDraft(chat, 'private', route: route);
        await db.draftsDao.restoreUnsentDraft(chat, 'public');
        expect(await db.draftsDao.draft(chat), isNull);
        expect(await db.draftsDao.xmppDraft(chat), (
          text: 'private',
          route: route,
        ));
        await db.draftsDao.clearSentDraft(chat, 'private', route: route);
        expect(await db.draftsDao.xmppDraft(chat), isNull);
      },
    );
  });

  group('pinned messages', () {
    Future<void> seed(String stanzaId) async {
      await db.conversationsDao.upsertChat('a@example.org');
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: 'a@example.org',
          sender: 'a@example.org/x',
          stanzaId: Value(stanzaId),
          body: 'body $stanzaId',
          incoming: true,
        ),
      );
    }

    test('two concurrent toggles cancel each other', () async {
      await Future.wait([
        db.pinsDao.togglePinned('a', 'm'),
        db.pinsDao.togglePinned('a', 'm'),
      ]);
      expect(await db.pinsDao.isPinned('a', 'm'), isFalse);
    });

    test('stale unpin actions cannot pin a message again', () async {
      await db.pinsDao.togglePinned('a', 'm');
      await db.pinsDao.togglePinned('b', 'm');
      await Future.wait([
        db.pinsDao.unpin('a', 'm'),
        db.pinsDao.unpin('a', 'm'),
      ]);
      expect(await db.pinsDao.isPinned('a', 'm'), isFalse);
      expect(await db.pinsDao.isPinned('b', 'm'), isTrue);
    });

    test('pinning and unpinning', () async {
      await seed('m1');
      expect(await db.pinsDao.isPinned('a@example.org', 'm1'), isFalse);
      await db.pinsDao.togglePinned('a@example.org', 'm1');
      expect(await db.pinsDao.isPinned('a@example.org', 'm1'), isTrue);
      await db.pinsDao.togglePinned('a@example.org', 'm1');
      expect(await db.pinsDao.isPinned('a@example.org', 'm1'), isFalse);
    });

    Future<Message> seedRow(String stanzaId) async {
      await seed(stanzaId);
      return (await db.messagesDao.messageWithStanzaId(
        'a@example.org',
        stanzaId,
      ))!;
    }

    Future<bool> pinRow(Message message, bool pinned) =>
        db.pinsDao.setMessagePinned(
          chatJid: 'a@example.org',
          rowId: message.id,
          stanzaId: message.stanzaId,
          pinned: pinned,
        );

    test(
      'setMessagePinned is idempotent and keeps existing pin order',
      () async {
        final m1 = await seedRow('m1');
        final m2 = await seedRow('m2');
        expect(await pinRow(m1, true), isTrue);
        expect(await pinRow(m1, true), isFalse);
        expect(await db.pinsDao.watchPinned('a@example.org').first, ['m1']);
        expect(await pinRow(m2, true), isTrue);
        expect(await db.pinsDao.watchPinned('a@example.org').first, [
          'm2',
          'm1',
        ]);
        // Re-pinning an existing row must not move it or add a duplicate.
        expect(await pinRow(m1, true), isFalse);
        expect(await db.pinsDao.watchPinned('a@example.org').first, [
          'm2',
          'm1',
        ]);
        expect(await pinRow(m1, false), isTrue);
        expect(await pinRow(m1, false), isFalse);
        expect(await db.pinsDao.watchPinned('a@example.org').first, ['m2']);
        expect(await pinRow(m2, false), isTrue);
        expect(await db.pinsDao.watchPinned('a@example.org').first, isEmpty);
        expect(
          await db.pinsDao.setMessagePinned(
            chatJid: 'a@example.org',
            rowId: 0,
            stanzaId: 'm1',
            pinned: true,
          ),
          isFalse,
        );
      },
    );

    test('concurrent setMessagePinned calls add exactly one pin', () async {
      final m1 = await seedRow('m1');
      final results = await Future.wait([pinRow(m1, true), pinRow(m1, true)]);
      expect(results.where((changed) => changed), hasLength(1));
      expect(await db.pinsDao.watchPinned('a@example.org').first, ['m1']);
    });

    test('a late colliding event id cannot be bound to either row', () async {
      final first = await seedRow('m1');
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: 'a@example.org',
          sender: 'a@example.org/y',
          stanzaId: const Value('m1'),
          body: 'other sender',
          incoming: true,
        ),
      );
      final rows = await (db.select(
        db.messages,
      )..where((m) => m.stanzaId.equals('m1'))).get();
      expect(rows, hasLength(2));
      final second = rows.firstWhere((m) => m.id != first.id);
      expect(await pinRow(first, true), isFalse);
      expect(await pinRow(second, true), isFalse);
      expect(await db.pinsDao.watchPinned('a@example.org').first, isEmpty);

      // A pin left over from an ambiguous history can still be cleaned up
      // explicitly from the pinned list.
      await db.pinsDao.togglePinned('a@example.org', 'm1');
      expect(await pinRow(first, false), isFalse);
      expect(await db.pinsDao.watchPinned('a@example.org').first, ['m1']);
      expect(await db.pinsDao.unpin('a@example.org', 'm1'), 1);
      expect(await db.pinsDao.watchPinned('a@example.org').first, isEmpty);
    });

    test('a stale menu cannot pin a retracted target', () async {
      final row = await seedRow('m1');
      await XmppMessageStore(db).markRetracted('a@example.org', 'm1');
      expect(await pinRow(row, true), isFalse);
      expect(await db.pinsDao.watchPinned('a@example.org').first, isEmpty);

      final pinned = await seedRow('m2');
      expect(await pinRow(pinned, true), isTrue);
      await XmppMessageStore(db).markRetracted('a@example.org', 'm2');
      // The stale unpin write is refused; the pinned list remains the
      // explicit cleanup path.
      expect(await pinRow(pinned, false), isFalse);
      expect(await db.pinsDao.watchPinned('a@example.org').first, ['m2']);
      expect(await db.pinsDao.unpin('a@example.org', 'm2'), 1);
      expect(await db.pinsDao.watchPinned('a@example.org').first, isEmpty);
    });

    test('a replaced row id cannot pin the new message', () async {
      final old = await seedRow('m1');
      await db.customStatement('DELETE FROM messages WHERE id = ?', [old.id]);
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: 'a@example.org',
          sender: 'a@example.org/y',
          stanzaId: const Value('m1'),
          body: 'replacement',
          incoming: true,
        ),
      );
      final replacement = (await db.messagesDao.messageWithStanzaId(
        'a@example.org',
        'm1',
      ))!;
      expect(replacement.id, isNot(old.id));
      expect(await pinRow(old, true), isFalse);
      expect(await db.pinsDao.watchPinned('a@example.org').first, isEmpty);
    });

    test('a message with no addressable id can never be pinned', () async {
      // Pinning nothing is worse than not offering the action: the entry
      // appears to have worked and there is nothing to unpin.
      await db.pinsDao.togglePinned('a@example.org', '');
      expect(await db.pinsDao.watchPinned('a@example.org').first, isEmpty);
    });

    test('are per conversation', () async {
      await db.conversationsDao.upsertChat('a@example.org');
      await db.conversationsDao.upsertChat('b@example.org');
      await db.pinsDao.togglePinned('a@example.org', 'm1');
      expect(await db.pinsDao.watchPinned('b@example.org').first, isEmpty);
      expect(await db.pinsDao.watchPinned('a@example.org').first, ['m1']);
    });

    test('the most recently pinned comes first', () async {
      await db.conversationsDao.upsertChat('a@example.org');
      await db.pinsDao.togglePinned('a@example.org', 'm1');
      await db.pinsDao.togglePinned('a@example.org', 'm2');
      // The one the user just pinned is the one they are looking for.
      expect(await db.pinsDao.watchPinned('a@example.org').first, ['m2', 'm1']);
    });

    test('a pinned message that is deleted still reads as pinned', () async {
      // Deleting a message does not unpin it. The pin is about "this is the one
      // that matters"; losing the pointer silently would make the user's own
      // choice evaporate because of somebody else's delete.
      await seed('m1');
      await db.pinsDao.togglePinned('a@example.org', 'm1');
      await XmppMessageStore(db).markRetracted('a@example.org', 'm1');
      expect(await db.pinsDao.watchPinned('a@example.org').first, ['m1']);
    });
  });
}
