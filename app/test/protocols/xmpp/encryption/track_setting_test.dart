// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

void main() {
  group('stored tokens', () {
    test(
      'global preferences require an explicit choice for plaintext',
      () async {
        final prefs = GlobalDatabase(NativeDatabase.memory());
        addTearDown(prefs.close);
        expect(await prefs.preferencesDao.globalTrack(), Track.omemo);
        for (final track in Track.values) {
          await prefs.preferencesDao.setGlobalTrack(track);
          expect(
            await prefs.preferencesDao.getString('global_track'),
            track.label,
          );
          expect(await prefs.preferencesDao.globalTrack(), track);
        }
        await prefs.preferencesDao.setString('global_track', 'broken');
        expect(await prefs.preferencesDao.globalTrack(), Track.omemo);
      },
    );

    test('an unrecognised value is not silently plaintext', () {
      // Returning null lets the caller choose the safe default; returning
      // Track.none here would send messages in the clear because of a typo.
      expect(Track.fromStored('encrypted'), isNull);
      expect(Track.fromStored(''), isNull);
      // Trailing whitespace is a real thing a hand-edit produces, and it must
      // not resolve to "the strongest available" by accident either.
      expect(Track.fromStored('PQ '), isNull);
    });
  });

  group('per-conversation override', () {
    late AccountDatabase db;
    setUp(() {
      db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
    });

    test('setting and clearing an override preserves chat activity', () async {
      const jid = 'bob@example.org';
      final activity = DateTime.utc(2026, 1, 2);
      await db.conversationsDao.upsertChat(jid, at: activity);
      expect(await db.conversationsDao.trackOverride(jid), isNull);
      for (final track in Track.values) {
        await db.conversationsDao.setTrackOverride(jid, track);
        expect(await db.conversationsDao.trackOverride(jid), track);
      }
      await db.conversationsDao.setTrackOverride(jid, null);
      expect(await db.conversationsDao.trackOverride(jid), isNull);
      expect(
        (await db.conversationsDao.watchChats().first).single.lastActivity
            .toUtc(),
        activity,
      );
    });

    test('a conversation with no row yet can still be pinned', () async {
      // The settings UI offers a track for any chat the user can see,
      // including one that has no messages and therefore no row yet.
      await db.conversationsDao.setTrackOverride(
        'new@example.org',
        Track.omemo,
      );
      expect(
        await db.conversationsDao.trackOverride('new@example.org'),
        Track.omemo,
      );
      // And the row it created must be a real chat, so the choice survives
      // being read back after a restart.
      expect(
        (await db.conversationsDao.watchChats().first).map((c) => c.jid),
        contains('new@example.org'),
      );
    });

    test('an override does not leak into a different conversation', () async {
      await db.conversationsDao.upsertChat('a@example.org');
      await db.conversationsDao.upsertChat('b@example.org');
      await db.conversationsDao.setTrackOverride('a@example.org', Track.none);
      expect(await db.conversationsDao.trackOverride('b@example.org'), isNull);
    });

    test('receiving a message does not wipe the choice', () async {
      // Every inbound message calls upsertChat. If that insert does not carry
      // track_override forward, the user's protocol choice is silently reset
      // to the global default by ordinary use — and to plaintext, if the
      // default is that.
      await db.conversationsDao.upsertChat('bob@example.org');
      await db.conversationsDao.setTrackOverride('bob@example.org', Track.none);
      await db.conversationsDao.upsertChat('bob@example.org');
      expect(
        await db.conversationsDao.trackOverride('bob@example.org'),
        Track.none,
      );

      await db.messagesDao.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value('bob@example.org'),
          sender: const Value('bob@example.org'),
          body: const Value('hi'),
          incoming: const Value(true),
        ),
      );
      expect(
        await db.conversationsDao.trackOverride('bob@example.org'),
        Track.none,
      );
    });

    test(
      'setting or clearing an override re-arms only that chat’s warning',
      () async {
        const bob = 'bob@example.org';
        const carol = 'carol@example.org';
        expect(await db.conversationsDao.plaintextAcknowledged(bob), isFalse);
        await db.conversationsDao.acknowledgePlaintext(carol);
        expect(await db.conversationsDao.plaintextAcknowledged(bob), isFalse);
        for (final track in [Track.omemo, null]) {
          await db.conversationsDao.acknowledgePlaintext(bob);
          expect(await db.conversationsDao.plaintextAcknowledged(bob), isTrue);
          await db.conversationsDao.setTrackOverride(bob, track);
          expect(await db.conversationsDao.plaintextAcknowledged(bob), isFalse);
          expect(
            await db.conversationsDao.plaintextAcknowledged(carol),
            isTrue,
          );
        }
      },
    );

    test('a failed warning reset rolls back the track change', () async {
      const jid = 'bob@example.org';
      await db.conversationsDao.setTrackOverride(jid, Track.pqOmemo);
      await db.conversationsDao.acknowledgePlaintext(jid);
      await db.customStatement('''
      CREATE TRIGGER fail_reset BEFORE DELETE ON meta
      BEGIN SELECT RAISE(ABORT, 'reset failed'); END
    ''');
      await expectLater(
        db.conversationsDao.setTrackOverride(jid, Track.none),
        throwsA(
          predicate<Object>((e) => e.toString().contains('reset failed')),
        ),
      );
      expect(await db.conversationsDao.trackOverride(jid), Track.pqOmemo);
      expect(await db.conversationsDao.plaintextAcknowledged(jid), isTrue);
    });
  });
}
