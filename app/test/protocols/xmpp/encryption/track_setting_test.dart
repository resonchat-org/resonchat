// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

void main() {
  group('stored tokens', () {
    test(
      'global preferences require an explicit choice for plaintext',
      () async {
        final prefs = PrefsDatabase(NativeDatabase.memory());
        addTearDown(prefs.close);
        expect(await prefs.globalTrack(), Track.standard);
        for (final track in Track.values) {
          await prefs.setGlobalTrack(track);
          expect(await prefs.getString('global_track'), track.label);
          expect(await prefs.globalTrack(), track);
        }
        await prefs.setString('global_track', 'broken');
        expect(await prefs.globalTrack(), Track.standard);
      },
    );

    test('an unrecognised value is not silently plaintext', () {
      // Returning null lets the caller choose the safe default; returning
      // Track.none here would send messages in the clear because of a typo.
      expect(Track.fromStored('encrypted'), isNull);
      expect(Track.fromStored(''), isNull);
      // Trailing whitespace is a real thing a hand-edit produces, and it must
      // not resolve to "the strongest available" by accident either.
      expect(Track.fromStored('O2 '), isNull);
    });
  });

  group('per-conversation override', () {
    late AppDatabase db;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
    });

    test('setting and clearing an override preserves chat activity', () async {
      const jid = 'bob@example.org';
      final activity = DateTime.utc(2026, 1, 2);
      await db.upsertChat(jid, at: activity);
      expect(await db.trackOverride(jid), isNull);
      for (final track in Track.values) {
        await db.setTrackOverride(jid, track);
        expect(await db.trackOverride(jid), track);
      }
      await db.setTrackOverride(jid, null);
      expect(await db.trackOverride(jid), isNull);
      expect(
        (await db.watchChats().first).single.lastActivity.toUtc(),
        activity,
      );
    });

    test('a conversation with no row yet can still be pinned', () async {
      // The settings UI offers a track for any chat the user can see,
      // including one that has no messages and therefore no row yet.
      await db.setTrackOverride('new@example.org', Track.standard);
      expect(await db.trackOverride('new@example.org'), Track.standard);
      // And the row it created must be a real chat, so the choice survives
      // being read back after a restart.
      expect(
        (await db.watchChats().first).map((c) => c.jid),
        contains('new@example.org'),
      );
    });

    test('an override does not leak into a different conversation', () async {
      await db.upsertChat('a@example.org');
      await db.upsertChat('b@example.org');
      await db.setTrackOverride('a@example.org', Track.none);
      expect(await db.trackOverride('b@example.org'), isNull);
    });

    test('receiving a message does not wipe the choice', () async {
      // Every inbound message calls upsertChat. If that insert does not carry
      // track_override forward, the user's protocol choice is silently reset
      // to the global default by ordinary use — and to plaintext, if the
      // default is that.
      await db.upsertChat('bob@example.org');
      await db.setTrackOverride('bob@example.org', Track.none);
      await db.upsertChat('bob@example.org');
      expect(await db.trackOverride('bob@example.org'), Track.none);

      await db.insertMessageRow(
        MessagesCompanion(
          chatJid: const Value('bob@example.org'),
          sender: const Value('bob@example.org'),
          body: const Value('hi'),
          incoming: const Value(true),
        ),
      );
      expect(await db.trackOverride('bob@example.org'), Track.none);
    });

    test(
      'setting or clearing an override re-arms only that chat’s warning',
      () async {
        const bob = 'bob@example.org';
        const carol = 'carol@example.org';
        expect(await db.plaintextAcknowledged(bob), isFalse);
        await db.acknowledgePlaintext(carol);
        expect(await db.plaintextAcknowledged(bob), isFalse);
        for (final track in [Track.standard, null]) {
          await db.acknowledgePlaintext(bob);
          expect(await db.plaintextAcknowledged(bob), isTrue);
          await db.setTrackOverride(bob, track);
          expect(await db.plaintextAcknowledged(bob), isFalse);
          expect(await db.plaintextAcknowledged(carol), isTrue);
        }
      },
    );

    test('a failed warning reset rolls back the track change', () async {
      const jid = 'bob@example.org';
      await db.setTrackOverride(jid, Track.pq);
      await db.acknowledgePlaintext(jid);
      await db.customStatement('''
      CREATE TRIGGER fail_reset BEFORE DELETE ON meta
      BEGIN SELECT RAISE(ABORT, 'reset failed'); END
    ''');
      await expectLater(
        db.setTrackOverride(jid, Track.none),
        throwsA(
          predicate<Object>((e) => e.toString().contains('reset failed')),
        ),
      );
      expect(await db.trackOverride(jid), Track.pq);
      expect(await db.plaintextAcknowledged(jid), isTrue);
    });
  });
}
