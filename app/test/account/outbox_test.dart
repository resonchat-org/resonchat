// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/message_schedule.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/auto_reply.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class _Service extends Fake implements XmppService {
  @override
  Set<String> blockedJids = {};
  int i = 0;
  @override
  String allocateStanzaId() => 'id${++i}';
}

class _Session extends Fake implements XmppSession {
  @override
  final _Service xmpp = _Service();
  @override
  bool outboxReady = false;
  final threads = <(String, String)>[];
  final stickers = <OutgoingSticker>[];
  final sent = <(String, String?, Track?)>[];
  @override
  MessagingService messaging(String id, {SendOptions? options}) =>
      _Sender(this, options as XmppSendOptions);
  @override
  ConnectionStatus status = ConnectionStatus.disconnected;
}

class _Sender extends Fake implements MessagingService {
  _Sender(this.session, this.options);
  final _Session session;
  final XmppSendOptions options;
  @override
  Future<ChatAttachResult> sendSticker(
    OutgoingSticker sticker, {
    String threadId = '',
    String threadParent = '',
    required AppLocalizations l10n,
    void Function()? onQueued,
  }) async {
    session.threads.add((threadId, threadParent));
    session.stickers.add(sticker);
    onQueued?.call();
    return const ChatAttachResult(sent: true, queued: true);
  }

  @override
  Future<ChatSendResult> sendText(
    String text, {
    required AppLocalizations l10n,
    required void Function() onQueued,
    String? submittedDraft,
    ChatReplyTarget? reply,
    String threadId = '',
    String threadParent = '',
  }) async {
    session.sent.add((text, options.originId, options.pinnedTrack));
    return const ChatSendResult(sent: true, queued: true);
  }
}

void main() {
  const id = 'alice@example.org';
  late AppDatabase db;
  late PrefsDatabase prefs;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    prefs = PrefsDatabase(NativeDatabase.memory());
    installAppPrefs(prefs);
    await db.upsertChat(id);
  });
  tearDown(() async {
    await db.close();
    await prefs.close();
  });

  group('automated sends', () {
    final l = lookupAppLocalizations(const Locale('en'));
    late DateTime now;
    late _Session session;
    late Outbox box;
    setUp(() async {
      now = DateTime.utc(2026, 3, 5, 8);
      session = _Session()
        ..status = ConnectionStatus.connected
        ..outboxReady = true;
      box = Outbox(session, db, now: () => now);
      addTearDown(() => box.close());
      await db.setTrackOverride(id, Track.omemo);
    });

    test('targeted reconnect sends only the selected anonymous room and rechecks room changes', () async {
      const other = 'other@example.org';
      session.outboxReady = false;
      for (final room in [id, other]) {
        await db.upsertChat(room, isGroup: true, mucNick: 'me');
        await box.enqueue(room, room, l);
      }
      session.outboxReady = true;
      await box.drain(only: id);
      expect(session.sent, [(id, 'id1', Track.none)]);
      expect(await db.plaintextAcknowledged(id), isFalse);
      await db.upsertChat(other, mucPrivateNonAnonymous: true);
      await box.drain();
      expect(session.sent, hasLength(1));
      await db.upsertChat(other, mucPrivateNonAnonymous: false);
      await box.drain();
      expect(session.sent.last, (other, 'id2', Track.none));
    });

    test('online enqueue does not retry an unrelated conversation', () async {
      const other = 'other@example.org';
      await db.upsertChat(other, isGroup: true, mucNick: 'me');
      session.outboxReady = false;
      await box.enqueue(other, 'unrelated', l);
      session.outboxReady = true;
      await box.enqueue(id, 'new', l);
      await box.drain(only: id);
      expect(session.sent, [('new', 'id2', Track.omemo)]);
      expect(await db.metaValue(Outbox.key(other)), isNotNull);
    });

    test('backlog replay spaces attempts and rechecks cancellation', () async {
      session.outboxReady = false;
      for (final text in ['first', 'cancelled', 'last']) {
        await box.enqueue(id, text, l);
      }
      session.outboxReady = true;
      final elapsed = Stopwatch()..start();
      final replay = box.drain();
      await db
          .watchMetaValue(Outbox.key(id))
          .firstWhere((raw) => Outbox.decode(raw).length == 2);
      await box.remove(id, 'id2');
      await replay;
      expect(elapsed.elapsedMilliseconds, greaterThanOrEqualTo(240));
      expect(session.sent.map((e) => e.$1), ['first', 'last']);
    });

    test('queued stickers keep the chosen format through reconnect', () async {
      session.outboxReady = false;
      for (final image in [true, false]) {
        await box.enqueue(
          id,
          'favorite',
          l,
          thread: 'topic',
          parent: 'root',
          sticker: OutgoingSticker(
            Uint8List.fromList([7, 8]),
            asImage: image,
            resourceId: 42,
          ),
        );
      }
      session.outboxReady = true;
      await box.drain();
      expect(session.threads, List.filled(2, ('topic', 'root')));
      expect(session.stickers.map((s) => s.asImage), [true, false]);
      expect(session.stickers.first.resourceId, 42);
      expect(session.stickers.last.bytes, [7, 8]);
    });

    test(
      'a live reply uses the same pinned send path without being replayed',
      () async {
        await saveAutoReply(
          const AutoReplyConfig(
            enabled: true,
            rules: [AutoReplyRule(id: 'a', pattern: 'hello', reply: 'away')],
          ),
          prefs: prefs,
        );
        for (var i = 0; i < 2; i++) {
          await box.onMessage(conversationId: id, eventId: '1', body: 'hello');
        }
        await box.drain();
        expect(session.sent, [('away', 'id1', Track.omemo)]);
      },
    );

    test(
      'missed days stay separate while the next occurrence sends on time',
      () async {
        now = DateTime(2026, 3, 5, 8);
        await box.scheduleText(
          id,
          'daily',
          DateTime(2026, 3, 5, 9),
          l,
          repeat: ScheduleRepeat.daily,
        );
        box.close();
        box = Outbox(session, db, now: () => now);
        final due = DateTime(2026, 3, 7, 9);
        now = due.subtract(const Duration(milliseconds: 1));
        await box.schedule.refresh();
        now = due;
        final rows = await box.schedule.watch().firstWhere(
          (rows) => rows.length == 3 && rows.last.at == DateTime(2026, 3, 8, 9),
        );
        expect(rows.map((m) => m.at.day), [5, 6, 8]);
        expect(rows.map((m) => m.needsConfirmation), [true, true, false]);
        expect(rows.map((m) => m.repeat), [
          ScheduleRepeat.once,
          ScheduleRepeat.once,
          ScheduleRepeat.daily,
        ]);
        expect(session.sent, [('daily', 'id3', Track.omemo)]);
        await box.schedule.refresh();
        expect(await box.schedule.confirm(rows[1]), isTrue);
        expect(await box.schedule.confirm(rows[1]), isFalse);
        await box.schedule.delete(rows.first);
        final next = (await box.schedule.watch().first).single;
        expect(next.id, rows.last.id);
        expect(next.at, DateTime(2026, 3, 8, 9));
        expect(session.sent.last, ('daily', 'id2', Track.omemo));
        expect(session.sent, hasLength(2));
      },
    );

    test('an unfinished confirmation does not hold the next timer', () async {
      now = DateTime(2026, 3, 5, 8);
      final started = Completer<void>();
      final finish = Completer<bool>();
      final sent = <String>[];
      final schedule = MessageSchedule(
        db,
        (chat, entry, _) async {
          if (entry['id'] == 'first') {
            started.complete();
            return finish.future;
          }
          sent.add(entry['id']);
          return true;
        },
        session.xmpp.allocateStanzaId,
        now: () => now,
      );
      addTearDown(schedule.close);
      await schedule.save(
        id,
        {'id': 'first', 'text': 'daily'},
        DateTime(2026, 3, 5, 9),
        repeat: ScheduleRepeat.daily,
      );
      now = DateTime(2026, 3, 5, 10);
      await schedule.refresh();
      final old = (await schedule.watch().first).first;
      final confirmation = schedule.confirm(old);
      await started.future;
      final due = DateTime(2026, 3, 6, 9);
      now = due.subtract(const Duration(milliseconds: 1));
      await schedule.refresh();
      now = due;
      await schedule.watch().firstWhere(
        (rows) => rows.last.at == DateTime(2026, 3, 7, 9),
      );
      expect(sent, ['id1']);
      finish.complete(true);
      expect(await confirmation, isTrue);
      expect((await schedule.watch().first).single.id, 'id2');
    });

    test(
      'cancelling weekly recurrence leaves old confirmations intact',
      () async {
        now = DateTime(2026, 3, 5, 8);
        await box.scheduleText(
          id,
          'weekly',
          DateTime(2026, 3, 5, 9),
          l,
          repeat: ScheduleRepeat.weekly,
        );
        now = DateTime(2026, 3, 13);
        await box.schedule.refresh();
        final rows = await box.schedule.watch().first;
        expect(rows.map((m) => m.at.day), [5, 12, 19]);
        await box.schedule.delete(rows.last);
        now = DateTime(2026, 4, 1);
        await box.schedule.refresh();
        final pending = await box.schedule.watch().first;
        expect(pending.map((m) => m.id), ['id1', 'id2']);
        expect(pending.every((m) => m.needsConfirmation), isTrue);
        expect(session.sent, isEmpty);
      },
    );

    test(
      'monthly edits preserve the selected day across a short month',
      () async {
        now = DateTime(2028, 1, 1);
        await box.scheduleText(
          id,
          'month',
          DateTime(2028, 1, 31, 9),
          l,
          repeat: ScheduleRepeat.monthly,
        );
        now = DateTime(2028, 2, 1);
        await box.schedule.refresh();
        final feb = (await box.schedule.watch().first).last;
        expect(feb.at, DateTime(2028, 2, 29, 9));
        await box.scheduleText(
          id,
          'edited',
          feb.at,
          l,
          repeat: feb.repeat,
          replacing: feb,
        );
        now = DateTime(2028, 3, 1);
        await box.schedule.refresh();
        final rows = await box.schedule.watch().first;
        expect(rows.map((m) => m.text), ['month', 'edited', 'edited']);
        expect(rows.last.at, DateTime(2028, 3, 31, 9));
      },
    );

    test(
      'clearing a chat during delivery keeps other due sends armed',
      () async {
        final sent = <String>[];
        final schedule = MessageSchedule(
          db,
          (chat, entry, _) async {
            sent.add(chat);
            await db.clearChatMessages(chat);
            return true;
          },
          session.xmpp.allocateStanzaId,
          now: () => now,
        );
        addTearDown(schedule.close);
        final due = now.add(const Duration(milliseconds: 10));
        for (final chat in [id, 'other@example.org']) {
          await schedule.save(
            chat,
            {'id': chat, 'text': 'test'},
            due,
            repeat: ScheduleRepeat.daily,
          );
        }
        now = due;
        await schedule
            .watch()
            .firstWhere((rows) => rows.isEmpty)
            .timeout(const Duration(seconds: 3));
        expect(sent, unorderedEquals([id, 'other@example.org']));
      },
    );

    test(
      'plaintext-only room schedules and delivers without a waiver',
      () async {
        await db.upsertChat(id, isGroup: true, mucNick: 'me');
        final due = now.add(const Duration(milliseconds: 1));
        expect(await box.scheduleText(id, 'room', due, l), isTrue);
        now = due;
        await box.schedule
            .watch()
            .firstWhere((rows) => rows.isEmpty)
            .timeout(const Duration(seconds: 3));
        expect(session.sent, [('room', 'id1', Track.none)]);
        expect(await db.plaintextAcknowledged(id), isFalse);
      },
    );

    test('only the live timer sends an on-time message, once', () async {
      final due = now.add(const Duration(milliseconds: 1));
      await box.scheduleText(id, 'on time', due, l);
      now = due;
      await box.schedule.watch().firstWhere((messages) => messages.isEmpty);
      await box.schedule.refresh();
      expect(session.sent, [('on time', 'id1', Track.omemo)]);
    });

    test(
      'a scheduled plaintext send cannot bypass a later encryption choice',
      () async {
        await db.setTrackOverride(id, Track.none);
        final due = now.add(const Duration(hours: 1));
        expect(await box.scheduleText(id, 'plaintext', due, l), isFalse);
        expect(await box.schedule.watch().first, isEmpty);
        await db.acknowledgePlaintext(id);
        expect(await box.scheduleText(id, 'plaintext', due, l), isTrue);
        await db.setTrackOverride(id, Track.pqOmemo);
        now = due;
        await box.schedule.refresh();
        final task = (await box.schedule.watch().first).single;
        expect(await box.schedule.confirm(task), isFalse);
        expect(session.sent, isEmpty);
      },
    );

    test('a delayed timer requests review, even if online', () async {
      final due = now.add(const Duration(milliseconds: 1));
      await box.scheduleText(id, 'late', due, l);
      now = due.add(const Duration(hours: 1));
      await box.schedule.watch().firstWhere(
        (rows) => rows.single.needsConfirmation,
      );
      expect(session.sent, isEmpty);
    });

    test(
      'restart after the deadline requires explicit confirmation exactly once',
      () async {
        final due = now.add(const Duration(hours: 2));
        await box.scheduleText(id, 'late', due, l);
        box.close();
        now = due.add(const Duration(seconds: 1));
        box = Outbox(session, db, now: () => now);
        await box.schedule.refresh();
        await box.drain();
        final task = (await box.schedule.watch().first).single;
        expect(task.needsConfirmation, isTrue);
        expect(session.sent, isEmpty);
        expect(
          await Future.wait([
            box.schedule.confirm(task),
            box.schedule.confirm(task),
          ]),
          [true, false],
        );
        expect(session.sent, [('late', 'id1', Track.omemo)]);
        expect(await box.schedule.watch().first, isEmpty);
      },
    );

    test(
      'offline deadline, reconnect and clock rollback never bypass review',
      () async {
        session.status = ConnectionStatus.disconnected;
        final due = now.add(const Duration(milliseconds: 1));
        await box.scheduleText(id, 'missed', due, l);
        now = due;
        final task = (await box.schedule.watch().firstWhere(
          (rows) => rows.single.needsConfirmation,
        )).single;
        expect(await box.schedule.confirm(task), isFalse);
        now = now.subtract(const Duration(hours: 1));
        session.status = ConnectionStatus.connected;
        box.update();
        await box.schedule.refresh();
        await box.drain();
        expect(session.sent, isEmpty);
        expect(
          (await box.schedule.watch().first).single.needsConfirmation,
          isTrue,
        );
        session.xmpp.blockedJids.add(id);
        expect(await box.schedule.confirm(task), isFalse);
        await box.schedule.delete(task);
        expect(await box.schedule.watch().first, isEmpty);
      },
    );

    test(
      'editing invalidates an open confirmation and does not block the queue',
      () async {
        final due = now.add(const Duration(minutes: 3));
        await box.scheduleText(id, 'old', due, l);
        now = due;
        await box.schedule.refresh();
        final old = (await box.schedule.watch().first).single;
        await box.scheduleText(
          id,
          'new',
          now.add(const Duration(hours: 1)),
          l,
          replacing: old,
        );
        expect(await box.schedule.confirm(old), isFalse);
        session.status = ConnectionStatus.disconnected;
        await box.enqueue(id, 'regular', l);
        session.status = ConnectionStatus.connected;
        await box.drain();
        expect(session.sent, [('regular', 'id3', Track.omemo)]);
        expect((await box.schedule.watch().first).single.text, 'new');
        await db.clearOutbox(id);
        await box.schedule.refresh();
        expect(await box.schedule.watch().first, isEmpty);
      },
    );
  });

  test('offline enqueue consumes only the submitted composer text', () async {
    final outbox = Outbox(_Session(), db);
    addTearDown(outbox.close);
    final l = lookupAppLocalizations(const Locale('en'));
    await db.setDraft(id, 'original');
    await outbox.enqueue(id, 'cleaned', l, submittedDraft: 'original');
    expect(await db.draft(id), isNull);
    expect(
      Outbox.decode(await db.metaValue(Outbox.key(id))).single['text'],
      'cleaned',
    );
    await db.setDraft(id, 'next');
    await outbox.enqueue(id, 'previous', l, submittedDraft: 'previous');
    expect(await db.draft(id), 'next');
  });

  test('a damaged queue is preserved and does not block other chats', () async {
    final session = _Session();
    final outbox = Outbox(session, db);
    final broken = Outbox.key('aaa');
    await db.setMetaValue(broken, '[{}]');
    final l = lookupAppLocalizations(const Locale('en'));
    await db.setTrackOverride(id, Track.omemo);
    await outbox.enqueue(id, 'ok', l);
    session.status = ConnectionStatus.connected;
    session.outboxReady = true;
    await outbox.drain();
    expect(session.sent, [('ok', 'id1', Track.omemo)]);
    expect(await db.metaValue(broken), '[{}]');
    outbox.close();
  });

  test(
    'removing a message cannot delete an attachment owned by another chat',
    () async {
      final outbox = Outbox(_Session(), db);
      addTearDown(outbox.close);
      await outbox.enqueue(
        id,
        'file',
        lookupAppLocalizations(const Locale('en')),
        bytes: [42],
      );
      await db.customStatement(
        "UPDATE queued_files SET conversation = 'other'",
      );
      expect(await db.queuedFile(id, 'id1'), isNull);
      await outbox.remove(id, 'id1');
      expect(await db.queuedFile('other', 'id1'), [42]);
    },
  );

  for (final blocked in [false, true]) {
    test(
      blocked
          ? 'blocked contacts stay queued'
          : 'connected sessions wait for bootstrap',
      () async {
        final session = _Session();
        final outbox = Outbox(session, db);
        addTearDown(outbox.close);
        await db.setTrackOverride(id, Track.omemo);
        await outbox.enqueue(
          id,
          'pending',
          lookupAppLocalizations(const Locale('en')),
        );
        session.status = ConnectionStatus.connected;
        session.outboxReady = blocked;
        if (blocked) session.xmpp.blockedJids.add(id);
        outbox.update();
        expect(outbox.online, blocked);
        await outbox.drain();
        expect(session.sent, isEmpty);
        session.xmpp.blockedJids.clear();
        session.outboxReady = true;
        outbox.update();
        await outbox.drain();
        expect(session.sent, [('pending', 'id1', Track.omemo)]);
      },
    );
  }

  test(
    'concurrent drains respect per-message tracks, consent and FIFO order',
    () async {
      final session = _Session();
      final outbox = Outbox(session, db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      for (final (text, track) in [
        ('first', Track.omemo),
        ('second', Track.none),
        ('third', Track.pqOmemo),
      ]) {
        await db.setTrackOverride(id, track);
        await outbox.enqueue(id, text, l);
      }
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent, [('first', 'id1', Track.omemo)]);
      await db.acknowledgePlaintext(id);
      await Future.wait([outbox.drain(), outbox.drain()]);
      expect(session.sent, [
        ('first', 'id1', Track.omemo),
        ('second', 'id2', Track.none),
        ('third', 'id3', Track.pqOmemo),
      ]);
    },
  );

  test(
    'outbox survives database reopen, skips existing echo and cleans file',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/account.db');
      final l = lookupAppLocalizations(const Locale('en'));
      final session = _Session();
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      await db.upsertChat(id);
      final outbox = Outbox(session, db);
      await outbox.enqueue(id, 'one', l, thread: 'thread');
      await outbox.enqueue(id, 'photo.png', l, bytes: [1, 2, 3]);
      outbox.close();
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      final restored = Outbox(session, db);
      final entries = Outbox.decode(await db.metaValue(Outbox.key(id)));
      expect(entries.first['thread'], 'thread');
      expect(await db.queuedFile(id, 'id2'), [1, 2, 3]);
      for (final item in entries) {
        await db.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: id,
            sender: 'me',
            body: 'sent',
            incoming: false,
            stanzaId: Value(item['id'] as String),
          ),
        );
      }
      session.status = ConnectionStatus.connected;
      await restored.remove('wrong', 'id2');
      expect(await db.queuedFile(id, 'id2'), [1, 2, 3]);
      session.outboxReady = true;
      await restored.drain();
      expect(await db.metaValue(Outbox.key(id)), isNull);
      expect(await db.queuedFile(id, 'id2'), isNull);
      restored.close();
    },
  );
}
