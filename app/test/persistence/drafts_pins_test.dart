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

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  group('drafts', () {
    test('preserves multiline text exactly within one conversation', () async {
      const text = '  first\nsecond  \n\nlast ';
      await db.setDraft('a@example.org', text);
      expect(await db.draft('a@example.org'), text);
      expect(await db.draft('b@example.org'), isNull);
    });

    for (final value in [null, '', '  \n ']) {
      test(
        'clearing with ${value == null ? "null" : "${value.length} blank characters"} removes the row',
        () async {
          await db.setDraft('a@example.org', 'something');
          await db.setDraft('a@example.org', value);
          expect(await db.metaValue('draft:a@example.org'), isNull);
        },
      );
    }

    test('send completion only clears the submitted draft', () async {
      const chat = '!room:example.org';
      await db.setDraft(chat, 'next');
      await db.clearSentDraft(chat, 'previous');
      expect(await db.draft(chat), 'next');
      await db.clearSentDraft(chat, 'next');
      expect(await db.draft(chat), isNull);
    });

    test(
      'navigation sees no submitted draft and rollback preserves newer input',
      () async {
        const chat = 'a@example.org';
        await db.setDraft(chat, 'submitted');
        await db.clearSentDraft(chat, 'submitted');
        expect(await db.draft(chat), isNull);
        await db.restoreUnsentDraft(chat, 'submitted');
        expect(await db.draft(chat), 'submitted');
        await db.setDraft(chat, 'next');
        await db.restoreUnsentDraft(chat, 'submitted');
        expect(await db.draft(chat), 'next');
      },
    );

    test(
      'a later submission finishing first cannot release an older draft',
      () async {
        const chat = 'a@example.org';
        await db.setDraft(chat, 'first');
        final first = db.beginDraftHandoff(chat);
        final second = db.beginDraftHandoff(chat);
        second();
        final reopened = db.draft(chat);
        await db.clearSentDraft(chat, 'first');
        first();
        expect(await reopened, isNull);
      },
    );

    test('a missing chat cannot acquire a shared draft', () async {
      await db.setDraft('', 'wrong chat');
      expect(await db.metaValue('draft:'), isNull);
      expect(await db.draft(''), isNull);
    });
  });

  group('pinned messages', () {
    Future<void> seed(String stanzaId) async {
      await db.upsertChat('a@example.org');
      await db.insertMessageRow(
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
      await Future.wait([db.togglePinned('a', 'm'), db.togglePinned('a', 'm')]);
      expect(await db.isPinned('a', 'm'), isFalse);
    });

    test('stale unpin actions cannot pin a message again', () async {
      await db.togglePinned('a', 'm');
      await db.togglePinned('b', 'm');
      await Future.wait([db.unpin('a', 'm'), db.unpin('a', 'm')]);
      expect(await db.isPinned('a', 'm'), isFalse);
      expect(await db.isPinned('b', 'm'), isTrue);
    });

    test('pinning and unpinning', () async {
      await seed('m1');
      expect(await db.isPinned('a@example.org', 'm1'), isFalse);
      await db.togglePinned('a@example.org', 'm1');
      expect(await db.isPinned('a@example.org', 'm1'), isTrue);
      await db.togglePinned('a@example.org', 'm1');
      expect(await db.isPinned('a@example.org', 'm1'), isFalse);
    });

    test('a message with no addressable id can never be pinned', () async {
      // Pinning nothing is worse than not offering the action: the entry
      // appears to have worked and there is nothing to unpin.
      await db.togglePinned('a@example.org', '');
      expect(await db.watchPinned('a@example.org').first, isEmpty);
    });

    test('are per conversation', () async {
      await db.upsertChat('a@example.org');
      await db.upsertChat('b@example.org');
      await db.togglePinned('a@example.org', 'm1');
      expect(await db.watchPinned('b@example.org').first, isEmpty);
      expect(await db.watchPinned('a@example.org').first, ['m1']);
    });

    test('the most recently pinned comes first', () async {
      await db.upsertChat('a@example.org');
      await db.togglePinned('a@example.org', 'm1');
      await db.togglePinned('a@example.org', 'm2');
      // The one the user just pinned is the one they are looking for.
      expect(await db.watchPinned('a@example.org').first, ['m2', 'm1']);
    });

    test('a pinned message that is deleted still reads as pinned', () async {
      // Deleting a message does not unpin it. The pin is about "this is the one
      // that matters"; losing the pointer silently would make the user's own
      // choice evaporate because of somebody else's delete.
      await seed('m1');
      await db.togglePinned('a@example.org', 'm1');
      await XmppMessageStore(db).markRetracted('a@example.org', 'm1');
      expect(await db.watchPinned('a@example.org').first, ['m1']);
    });
  });
}
