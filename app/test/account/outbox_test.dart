// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/account/message_schedule.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/auto_reply.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/delivery.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class _Service extends Fake implements XmppService {
  @override
  Set<String> blockedJids = {};
  int i = 0;
  bool needsReview = false;
  Completer<void>? waitingForKeys;
  int device = 1;
  @override
  Future<List<String>?> prepareEncryptedSend(
    String target,
    Track track, {
    required bool group,
    ReviewTrustFn? review,
    bool warmOnly = false,
    SendPreparation? preparation,
  }) async {
    if (waitingForKeys case final pending?) await pending.future;
    if (needsReview &&
        (review == null ||
            !await review(
              SendReview(track: track, members: [target], group: group),
            ))) {
      return null;
    }
    await preparation?.bindScope([target, track.stored, device]);
    return [target];
  }

  @override
  String allocateStanzaId() => 'id${++i}';
}

class _Session extends Fake implements XmppSession {
  @override
  final _Service xmpp = _Service();
  @override
  final account = StoredAccount(
    id: 'account',
    config: const XmppConfig('me@example.org', '', null),
  );
  Completer<void>? pending;
  @override
  bool outboxReady = false;
  final threads = <(String, String)>[];
  final stickers = <OutgoingSticker>[];
  final sent = <(String, String?, Track?)>[];
  ChatSendResult? sendResult;
  @override
  OutgoingTransport transport(String id, XmppSendOptions options) =>
      _Sender(this, options);
  @override
  ConnectionStatus status = ConnectionStatus.disconnected;
}

class _FailedMessage extends Fake implements ChatMessage {
  _FailedMessage(this.conversationId);
  @override
  final String conversationId;
}

class _Sender extends Fake implements MessagingService, OutgoingTransport {
  _Sender(this.session, this.options);
  final _Session session;
  final XmppSendOptions options;
  final retryStarted = Completer<void>();
  @override
  Future<bool> retry(
    ChatMessage message,
    AppLocalizations l, {
    String? edited,
  }) async {
    retryStarted.complete();
    await session.pending?.future;
    return true;
  }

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
    if (session.sendResult case final result?) return result;
    session.sent.add((text, options.originId, options.pinnedTrack));
    onQueued();
    await session.pending?.future;
    return const ChatSendResult(sent: true, queued: true);
  }
}

void main() {
  const id = 'alice@example.org';
  late AccountDatabase db;
  late GlobalDatabase prefs;
  setUp(() async {
    db = AccountDatabase(NativeDatabase.memory());
    prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    await db.conversationsDao.upsertChat(id);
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
      box = Outbox(XmppDelivery(session, db), db, now: () => now);
      addTearDown(() => box.close());
      await db.conversationsDao.setTrackOverride(id, Track.omemo);
    });

    test(
      'restart advances a committed occurrence without review or resend',
      () async {
        final at = now.add(const Duration(hours: 1));
        await box.scheduleText(
          id,
          'daily',
          at,
          l,
          repeat: ScheduleRepeat.daily,
        );
        final row = (await db.outboxDao.activeSchedules()).single;
        await db.transaction(
          () => db.outboxDao.handoff(id, row.token, expected: row),
        );
        expect(await box.schedule.watch().first, isEmpty);
        box.close();
        now = at;
        box = Outbox(XmppDelivery(session, db), db, now: () => now);
        await box.schedule.refresh();
        final next = (await db.outboxDao.activeSchedules()).single;
        expect(next.token, isNot(row.token));
        expect(next.committed, isFalse);
        expect(
          (await box.schedule.watch().first).single.needsConfirmation,
          isFalse,
        );
        expect(session.sent, isEmpty);
      },
    );

    for (final needsReview in [true, false]) {
      test(
        'cancelling key lookup ignores late results (review: $needsReview)',
        () async {
          final keys = session.xmpp.waitingForKeys = Completer<void>();
          session.xmpp.needsReview = needsReview;
          final handle = Completer<void Function()>();
          var reviews = 0, finished = 0;
          await db.draftsDao.setDraft(id, 'draft');
          final result = box.submit(
            id,
            const TextContent('draft', submittedDraft: 'draft'),
            l,
            confirm: ChatTrackConfirm(
              confirmPlaintext: ({required contact, required alternative}) =>
                  fail('downgrade'),
              onKeyLookup: (cancel) {
                if (cancel == null) {
                  finished++;
                } else {
                  handle.complete(cancel);
                }
              },
              reviewTrust: (_) async {
                reviews++;
                return true;
              },
            ),
          );
          final cancel = await handle.future;
          cancel();
          cancel();
          expect(
            await result.timeout(const Duration(seconds: 2)),
            isA<Cancelled>(),
          );
          expect(finished, 1);
          keys.complete();
          await Future<void>.delayed(Duration.zero);
          expect(reviews, 0);
          expect(finished, 1);
          expect(session.sent, isEmpty);
          expect(await db.outboxDao.watchPending(id).first, isEmpty);
          expect(await db.draftsDao.draft(id), 'draft');
        },
      );
    }

    test(
      'key progress ends before review and never runs for plaintext',
      () async {
        session.xmpp.needsReview = true;
        final events = <String>[];
        final confirm = ChatTrackConfirm(
          confirmPlaintext: ({required contact, required alternative}) async =>
              true,
          onKeyLookup: (cancel) => events.add(cancel == null ? 'end' : 'start'),
          reviewTrust: (_) async {
            events.add('review');
            return true;
          },
        );
        expect(
          await box.submit(
            id,
            const TextContent('encrypted'),
            l,
            confirm: confirm,
          ),
          isA<Accepted>(),
        );
        expect(events, ['start', 'end', 'review']);
        events.clear();
        await db.conversationsDao.setTrackOverride(id, Track.none);
        expect(
          await box.submit(id, const TextContent('plain'), l, confirm: confirm),
          isA<Accepted>(),
        );
        expect(events, isEmpty);
      },
    );

    test(
      'key lookup failure dismisses progress without accepting a message',
      () async {
        final keys = session.xmpp.waitingForKeys = Completer<void>();
        final started = Completer<void>();
        var finished = false;
        final result = box.submit(
          id,
          const TextContent('hello'),
          l,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({required contact, required alternative}) =>
                fail('downgrade'),
            reviewTrust: (_) async => true,
            onKeyLookup: (cancel) {
              if (cancel == null) {
                finished = true;
              } else {
                started.complete();
              }
            },
          ),
        );
        await started.future;
        keys.completeError(const SendKeysUnavailable());
        expect(await result, isA<Rejected>());
        expect(finished, isTrue);
        expect(session.sent, isEmpty);
      },
    );

    for (final busy in [false, true]) {
      test(
        'a closed review cannot consume a draft or enqueue (busy: $busy)',
        () async {
          final first = Completer<void>();
          if (busy) {
            session.pending = first;
            await box.submit(id, const TextContent('first'), l);
          } else {
            session.outboxReady = false;
          }
          session.xmpp.needsReview = true;
          final opened = Completer<void>();
          final decision = Completer<bool>();
          await db.draftsDao.setDraft(id, 'draft');
          final result = box.submit(
            id,
            const TextContent('draft', submittedDraft: 'draft'),
            l,
            confirm: ChatTrackConfirm(
              confirmPlaintext: ({required contact, required alternative}) =>
                  fail('downgrade'),
              reviewTrust: (_) {
                opened.complete();
                return decision.future;
              },
            ),
          );
          await opened.future;
          expect(await db.outboxDao.watchPending(id).first, isEmpty);
          expect(await db.draftsDao.draft(id), 'draft');
          decision.complete(false);
          expect(await result, isA<Cancelled>());
          first.complete();
          session.outboxReady = true;
          await box.drain();
          expect(session.sent.map((e) => e.$1), [if (busy) 'first']);
          expect(await db.draftsDao.draft(id), 'draft');
          expect(await db.outboxDao.watchPending(id).first, isEmpty);
        },
      );
    }

    test(
      'a stale approval fails visibly and never auto-retries after restart',
      () async {
        session.outboxReady = false;
        final accepted =
            await box.submit(id, const TextContent('approved'), l) as Accepted;
        box.close();
        final restored = Outbox(XmppDelivery(session, db), db);
        addTearDown(restored.close);
        session.xmpp.device++;
        session.outboxReady = true;
        await restored.drain();
        expect(await db.outboxDao.hasPending(id), isFalse);
        expect(await db.outboxDao.failed(id, accepted.id.token), isNotNull);
        session.xmpp.device--;
        await restored.drain();
        expect(session.sent, isEmpty);
        expect(
          await restored.retryPending(
            id,
            accepted.id.token,
            ChatTrackConfirm(
              confirmPlaintext: ({required contact, required alternative}) =>
                  fail('downgrade'),
            ),
          ),
          isTrue,
        );
        await db.outboxDao.watchPending(id).firstWhere((rows) => rows.isEmpty);
        expect(session.sent.single.$1, 'approved');
      },
    );

    test(
      'leaving the originating page while keys load cancels admission',
      () async {
        session.xmpp.needsReview = true;
        var closed = false;
        await db.draftsDao.setDraft(id, 'keep');
        final result = await box.submit(
          id,
          const TextContent('keep', submittedDraft: 'keep'),
          l,
          confirm: ChatTrackConfirm(
            isCancelled: () => closed,
            confirmPlaintext: ({required contact, required alternative}) =>
                fail('downgrade'),
            reviewTrust: (_) async {
              closed = true;
              return true;
            },
          ),
        );
        expect(result, isA<Cancelled>());
        expect(session.sent, isEmpty);
        expect(await db.draftsDao.draft(id), 'keep');
        expect(await db.outboxDao.watchPending(id).first, isEmpty);
      },
    );

    test('a stalled replay does not hold the next conversation', () async {
      const other = 'other@example.org';
      await db.conversationsDao.upsertChat(other);
      await db.conversationsDao.setTrackOverride(other, Track.omemo);
      session.outboxReady = false;
      await box.submit(id, const TextContent('first'), l);
      await box.submit(other, const TextContent('second'), l);
      final pending = session.pending = Completer<void>();
      session.outboxReady = true;
      final drain = box.drain();
      try {
        for (var i = 0; i < 100 && session.sent.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(session.sent.map((item) => item.$1), ['first', 'second']);
      } finally {
        pending.complete();
        await drain;
      }
    });

    test('retries share the conversation slot with new submissions', () async {
      final service = _Sender(session, const XmppSendOptions());
      final pending = session.pending = Completer<void>();
      final message = _FailedMessage(id);
      final retry = box.retry(service, message, l);
      await service.retryStarted.future;
      expect(await box.retry(service, message, l), isFalse);
      expect(
        await box.submit(id, const TextContent('next'), l),
        isA<Accepted>(),
      );
      expect(session.sent, isEmpty);
      pending.complete();
      expect(await retry, isTrue);
      await db.outboxDao.watchPending(id).firstWhere((rows) => rows.isEmpty);
      expect(session.sent.single.$1, 'next');
    });

    test('a committed send releases input but keeps subsequent messages in FIFO order', () async {
      final pending = session.pending = Completer<void>();
      final first = await box.submit(id, const TextContent('first'), l);
      expect((first as Accepted).id, (
        accountId: 'account',
        conversationId: id,
        token: 'id1',
      ));
      expect(
        await box.submit(id, const TextContent('second'), l),
        isA<Accepted>(),
      );
      expect(session.sent.map((s) => s.$1), ['first']);
      expect((await db.outboxDao.pending(id)).single.body, 'second');
      pending.complete();
      await db.outboxDao.watchPending(id).firstWhere((rows) => rows.isEmpty);
      expect(session.sent.map((s) => s.$1), ['first', 'second']);
    });

    test(
      'a blocked OMEMO submission keeps the draft until explicit resubmission',
      () async {
        const draft = ' private message ';
        const content = TextContent('private message', submittedDraft: draft);
        await db.draftsDao.setDraft(id, draft);
        session.xmpp.blockedJids.add(id);

        expect(await box.submit(id, content, l), isA<Rejected>());
        expect(await db.draftsDao.draft(id), draft);
        expect(await db.outboxDao.pending(id), isEmpty);
        expect(await db.conversationsDao.plaintextAcknowledged(id), isFalse);
        expect(session.sent, isEmpty);

        session.xmpp.blockedJids.remove(id);
        await box.drain();
        expect(session.sent, isEmpty);
        expect(await db.draftsDao.draft(id), draft);

        final result = await box.submit(id, content, l);
        expect(result, isA<Accepted>());
        await box.drain();
        expect(session.sent, [
          ('private message', (result as Accepted).id.token, Track.omemo),
        ]);
        expect(await db.outboxDao.pending(id), isEmpty);
      },
    );

    test(
      'changed protection cannot enter the queue after batch review',
      () async {
        session.outboxReady = false;
        await db.conversationsDao.setTrackOverride(id, Track.none);
        await db.conversationsDao.acknowledgePlaintext(id);
        final result = await box.submit(
          id,
          const TextContent('private'),
          l,
          expectedEncryption: true,
        );
        expect(result, isA<Rejected>());
        expect(await db.outboxDao.pending(id), isEmpty);
        expect(session.sent, isEmpty);
      },
    );

    test('offline submission hands off the exact draft and preserves thread and reply', () async {
      session.outboxReady = false;
      await db.draftsDao.setDraft(id, ' raw ');
      final result = await box.submit(
        id,
        const TextContent('raw', submittedDraft: ' raw '),
        l,
        thread: (id: 'topic', parent: 'root'),
        reply: (id: 'r', author: 'A', body: 'quote'),
      );
      final job = (await db.outboxDao.pending(id)).single;
      expect(job.token, (result as Accepted).id.token);
      expect(result.queued, isTrue);
      expect((job.thread, job.parent, job.replyId), ('topic', 'root', 'r'));
      expect(await db.draftsDao.draft(id), isNull);
      expect(session.sent, isEmpty);
    });

    test(
      'queue policy follows readiness and only the destination backlog',
      () async {
        const other = 'other@example.org';
        await db.conversationsDao.upsertChat(other);
        await db.conversationsDao.setTrackOverride(other, Track.omemo);
        session.outboxReady = false;
        await box.submit(id, const TextContent('first'), l);
        expect(await db.outboxDao.hasPending(id), isTrue);
        session.outboxReady = true;
        const copy = ForwardContent.text('copy');
        expect(await box.forward(id, copy, l), isNull);
        expect(await box.forward(other, copy, l), isNotNull);
        await box.drain();
        expect(await box.forward(id, copy, l), isNotNull);
        expect(session.sent.map((entry) => entry.$1), [
          'copy',
          'first',
          'copy',
        ]);
      },
    );

    test('invalid private targets cannot become public queued sends', () async {
      session.outboxReady = false;
      await expectLater(
        box.submit(
          id,
          const TextContent('private'),
          l,
          privateRecipient: 'nick',
        ),
        completion(isA<Rejected>()),
      );
      await db.conversationsDao.upsertChat(id, isGroup: true, mucNick: 'me');
      await expectLater(
        box.submit(id, const TextContent('private'), l, privateRecipient: ''),
        completion(isA<Rejected>()),
      );
      expect(await db.outboxDao.hasPending(id), isFalse);
    });

    test('targeted reconnect sends only the selected anonymous room and rechecks room changes', () async {
      const other = 'other@example.org';
      session.outboxReady = false;
      for (final room in [id, other]) {
        await db.conversationsDao.upsertChat(
          room,
          isGroup: true,
          mucNick: 'me',
        );
        await box.submit(room, TextContent(room), l);
      }
      session.outboxReady = true;
      await box.drain(only: id);
      expect(session.sent, [(id, 'id1', Track.none)]);
      expect(await db.conversationsDao.plaintextAcknowledged(id), isFalse);
      await db.conversationsDao.upsertChat(other, mucPrivateNonAnonymous: true);
      await box.drain();
      expect(session.sent, hasLength(1));
      await db.conversationsDao.upsertChat(
        other,
        mucPrivateNonAnonymous: false,
      );
      await box.drain();
      expect(session.sent, hasLength(1));
      expect(await db.outboxDao.failed(other, 'id2'), isNotNull);
    });

    test('online enqueue does not retry an unrelated conversation', () async {
      const other = 'other@example.org';
      await db.conversationsDao.upsertChat(other, isGroup: true, mucNick: 'me');
      session.outboxReady = false;
      await box.submit(other, TextContent('unrelated'), l);
      session.outboxReady = true;
      await box.submit(id, TextContent('new'), l);
      await box.drain(only: id);
      expect(session.sent, [('new', 'id2', Track.omemo)]);
      expect(await db.outboxDao.hasPending(other), isTrue);
    });

    test('backlog replay spaces attempts and rechecks cancellation', () async {
      session.outboxReady = false;
      for (final text in ['first', 'cancelled', 'last']) {
        await box.submit(id, TextContent(text), l);
      }
      session.outboxReady = true;
      final elapsed = Stopwatch()..start();
      final replay = box.drain();
      await db.outboxDao.watchPending(id).firstWhere((raw) => raw.length == 2);
      await db.outboxDao.remove(id, 'id2');
      await replay;
      expect(elapsed.elapsedMilliseconds, greaterThanOrEqualTo(240));
      expect(session.sent.map((e) => e.$1), ['first', 'last']);
    });

    test('queued stickers keep the chosen format through reconnect', () async {
      session.outboxReady = false;
      for (final image in [true, false]) {
        await box.submit(
          id,
          StickerContent(
            OutgoingSticker(
              Uint8List.fromList([7, 8]),
              asImage: image,
              resourceId: 42,
            ),
          ),
          l,
          thread: (id: 'topic', parent: 'root'),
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
        box = Outbox(XmppDelivery(session, db), db, now: () => now);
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
        (entry, _) async {
          if (entry.token == 'first') {
            started.complete();
            return finish.future;
          }
          sent.add(entry.token);
          return true;
        },
        session.xmpp.allocateStanzaId,
        now: () => now,
      );
      addTearDown(schedule.close);
      await schedule.save(
        outgoingJob(id, 'first', 'daily'),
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
          (entry, _) async {
            final chat = entry.conversation;
            sent.add(chat);
            await db.messagesDao.clearChatMessages(chat);
            return true;
          },
          session.xmpp.allocateStanzaId,
          now: () => now,
        );
        addTearDown(schedule.close);
        final due = now.add(const Duration(milliseconds: 10));
        for (final chat in [id, 'other@example.org']) {
          await schedule.save(
            outgoingJob(chat, chat, 'test'),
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
        await db.conversationsDao.upsertChat(id, isGroup: true, mucNick: 'me');
        final due = now.add(const Duration(milliseconds: 1));
        expect(await box.scheduleText(id, 'room', due, l), isTrue);
        now = due;
        await box.schedule
            .watch()
            .firstWhere((rows) => rows.isEmpty)
            .timeout(const Duration(seconds: 3));
        expect(session.sent, [('room', 'id1', Track.none)]);
        expect(await db.conversationsDao.plaintextAcknowledged(id), isFalse);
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
        await db.conversationsDao.setTrackOverride(id, Track.none);
        final due = now.add(const Duration(hours: 1));
        expect(await box.scheduleText(id, 'plaintext', due, l), isFalse);
        expect(await box.schedule.watch().first, isEmpty);
        await db.conversationsDao.acknowledgePlaintext(id);
        expect(await box.scheduleText(id, 'plaintext', due, l), isTrue);
        await db.conversationsDao.setTrackOverride(id, Track.pqOmemo);
        now = due;
        await box.schedule.refresh();
        final task = (await box.schedule.watch().first).single;
        expect(await box.schedule.confirm(task), isFalse);
        expect((await box.schedule.watch().first).single.id, task.id);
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
        box = Outbox(XmppDelivery(session, db), db, now: () => now);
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
        await box.submit(id, TextContent('regular'), l);
        session.status = ConnectionStatus.connected;
        await box.drain();
        expect(session.sent, [('regular', 'id3', Track.omemo)]);
        expect((await box.schedule.watch().first).single.text, 'new');
        await db.outboxDao.clearOutbox(id);
        await box.schedule.refresh();
        expect(await box.schedule.watch().first, isEmpty);
      },
    );
  });

  test('offline enqueue consumes only the submitted composer text', () async {
    final outbox = Outbox(XmppDelivery(_Session(), db), db);
    addTearDown(outbox.close);
    final l = lookupAppLocalizations(const Locale('en'));
    await db.draftsDao.setDraft(id, 'original');
    await outbox.submit(
      id,
      const TextContent('cleaned', submittedDraft: 'original'),
      l,
    );
    expect(await db.draftsDao.draft(id), isNull);
    expect((await db.outboxDao.pending(id)).single.body, 'cleaned');
    await db.draftsDao.setDraft(id, 'next');
    await outbox.submit(
      id,
      const TextContent('previous', submittedDraft: 'previous'),
      l,
    );
    expect(await db.draftsDao.draft(id), 'next');
  });

  test(
    'reconnect never sends plaintext after global encryption is enabled',
    () async {
      final session = _Session();
      final box = Outbox(XmppDelivery(session, db), db);
      addTearDown(box.close);
      await prefs.preferencesDao.setGlobalTrack(Track.none);
      await db.conversationsDao.acknowledgePlaintext(id);
      final l = lookupAppLocalizations(const Locale('en'));
      expect(
        await box.submit(id, const TextContent('offline'), l),
        isA<Accepted>(),
      );
      await prefs.preferencesDao.setGlobalTrack(Track.omemo);
      expect(
        await box.submit(id, const TextContent('encrypted'), l),
        isA<Accepted>(),
      );
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await box.drain();
      expect(session.sent, [('encrypted', 'id2', Track.omemo)]);
      expect((await db.outboxDao.failed(id, 'id1'))?.body, 'offline');
    },
  );

  test('a damaged queue is preserved and does not block other chats', () async {
    final session = _Session();
    final outbox = Outbox(XmppDelivery(session, db), db);
    await db.outboxDao.enqueue(outgoingJob('aaa', 'broken', 'missing track'));
    final l = lookupAppLocalizations(const Locale('en'));
    await db.conversationsDao.setTrackOverride(id, Track.omemo);
    await outbox.submit(id, TextContent('ok'), l);
    session.status = ConnectionStatus.connected;
    session.outboxReady = true;
    await outbox.drain();
    expect(session.sent, [('ok', 'id1', Track.omemo)]);
    expect((await db.outboxDao.pending('aaa')).single.token, 'broken');
    outbox.close();
  });

  test(
    'removing a message cannot delete an attachment owned by another chat',
    () async {
      final outbox = Outbox(XmppDelivery(_Session(), db), db);
      addTearDown(outbox.close);
      await outbox.submit(
        id,
        AttachmentContent([42], fileName: 'file'),
        lookupAppLocalizations(const Locale('en')),
      );
      await db.customStatement(
        "UPDATE queued_files SET conversation = 'other'",
      );
      expect(await db.outboxDao.queuedFile(id, 'id1'), isNull);
      await db.outboxDao.remove(id, 'id1');
      expect(await db.outboxDao.queuedFile('other', 'id1'), [42]);
    },
  );

  for (final blocked in [false, true]) {
    test(
      blocked
          ? 'blocked contacts stay queued'
          : 'connected sessions wait for bootstrap',
      () async {
        final session = _Session();
        final outbox = Outbox(XmppDelivery(session, db), db);
        addTearDown(outbox.close);
        await db.conversationsDao.setTrackOverride(id, Track.omemo);
        await outbox.submit(
          id,
          const TextContent('pending'),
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
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      for (final (text, track) in [
        ('first', Track.omemo),
        ('second', Track.none),
        ('third', Track.pqOmemo),
      ]) {
        await db.conversationsDao.setTrackOverride(id, track);
        final result = await outbox.submit(id, TextContent(text), l);
        expect(
          result,
          track == Track.none ? isA<Cancelled>() : isA<Accepted>(),
        );
      }
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await db.conversationsDao.acknowledgePlaintext(id);
      await Future.wait([outbox.drain(), outbox.drain()]);
      expect(session.sent, [
        ('first', 'id1', Track.omemo),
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
      db = AccountDatabase(NativeDatabase(file));
      await db.conversationsDao.upsertChat(id);
      final outbox = Outbox(XmppDelivery(session, db), db);
      await outbox.submit(
        id,
        const TextContent('one'),
        l,
        thread: (id: 'thread', parent: ''),
      );
      await outbox.submit(
        id,
        AttachmentContent([1, 2, 3], fileName: 'photo.png'),
        l,
      );
      outbox.close();
      await db.close();
      db = AccountDatabase(NativeDatabase(file));
      final restored = Outbox(XmppDelivery(session, db), db);
      final entries = await db.outboxDao.pending(id);
      expect(entries.first.thread, 'thread');
      expect(await db.outboxDao.queuedFile(id, 'id2'), [1, 2, 3]);
      for (final item in entries) {
        await db.messagesDao.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: id,
            sender: 'me',
            body: 'sent',
            incoming: false,
            stanzaId: Value(item.token),
            sendStatus: const Value(MessageSendStatus.send),
          ),
        );
      }
      session.status = ConnectionStatus.connected;
      await db.outboxDao.remove('wrong', 'id2');
      expect(await db.outboxDao.queuedFile(id, 'id2'), [1, 2, 3]);
      session.outboxReady = true;
      await restored.drain();
      expect(await db.outboxDao.hasPending(id), isFalse);
      expect(await db.outboxDao.queuedFile(id, 'id2'), isNull);
      restored.close();
    },
  );

  test(
    'startup recovery detaches terminal row results and replays unhanded tasks',
    () async {
      final session = _Session();
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.conversationsDao.setTrackOverride(id, Track.omemo);
      for (final status in [
        MessageSendStatus.waiting,
        MessageSendStatus.unsend,
      ]) {
        session.status = ConnectionStatus.disconnected;
        session.outboxReady = false;
        await outbox.submit(id, const TextContent('already handed'), l);
        await outbox.submit(id, const TextContent('never handed'), l);
        final entries = (await db.outboxDao.pending(id));
        expect(entries, hasLength(2));
        // The first task reached its durable row before the process stopped.
        // Recovery marks it failed; the Outbox must not replay or silently
        // drop that row, and it detaches only because the row is now terminal.
        await db.messagesDao.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: id,
            sender: 'me',
            body: 'already handed',
            incoming: false,
            stanzaId: Value(entries[0].token),
            sendStatus: Value(status),
          ),
        );
        expect(await db.messagesDao.failInterruptedSends(), 1);
        session.status = ConnectionStatus.connected;
        session.outboxReady = true;
        await outbox.drain();
        expect(await db.outboxDao.hasPending(id), isFalse);
        final row = await db.messagesDao.messageWithStanzaId(
          id,
          entries[0].token,
        );
        expect(row?.sendStatus, MessageSendStatus.sendFailed);
        expect(row?.body, 'already handed');
      }
      expect(session.sent.map((e) => e.$1), ['never handed', 'never handed']);
    },
  );

  group('XMPP outbox history', () {
    final l = lookupAppLocalizations(const Locale('en'));
    late _Session session;
    late Outbox outbox;

    setUp(() async {
      session = _Session();
      outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      await db.conversationsDao.setTrackOverride(id, Track.omemo);
    });

    Future<List<String>> pendingTokens() async =>
        (await db.outboxDao.pending(id)).map((e) => e.token).toList();

    void connect() {
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
    }

    Future<void> seedAmbiguousHistory(String token) async {
      final incoming = await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: id,
          body: 'received',
          incoming: true,
          stanzaId: Value(token),
        ),
      );
      final outgoing = await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'already sent',
          incoming: false,
          stanzaId: Value(token),
          sendStatus: const Value(MessageSendStatus.send),
        ),
      );
      expect((await db.messagesDao.messageById(incoming))?.incoming, isTrue);
      expect((await db.messagesDao.messageById(outgoing))?.incoming, isFalse);
      expect(await db.messagesDao.messageWithStanzaId(id, token), isNull);
    }

    test(
      'incoming and outgoing rows sharing a token pause the queue',
      () async {
        await outbox.submit(id, const TextContent('already sent'), l);
        await outbox.submit(id, const TextContent('after'), l);
        final entries = await db.outboxDao.pending(id);
        expect(entries, hasLength(2));
        await seedAmbiguousHistory(entries.first.token);
        connect();
        for (var attempt = 0; attempt < 2; attempt++) {
          await outbox.drain();
          expect(session.sent, isEmpty);
          expect(await db.outboxDao.pending(id), entries);
        }
      },
    );

    test('no local row sends the original token exactly once', () async {
      await outbox.submit(id, const TextContent('never handed'), l);
      final token = (await pendingTokens()).single;
      connect();
      for (var attempt = 0; attempt < 2; attempt++) {
        await outbox.drain();
        expect(await pendingTokens(), isEmpty);
        expect(session.sent, [('never handed', token, Track.omemo)]);
      }
    });

    test(
      'an ambiguous live send rejects without consuming the draft',
      () async {
        await seedAmbiguousHistory('id1');
        await db.draftsDao.setDraft(id, 'new');
        connect();
        const content = TextContent('new', submittedDraft: 'new');
        expect(await outbox.submit(id, content, l), isA<Rejected>());
        expect(await db.draftsDao.draft(id), 'new');
        expect(await pendingTokens(), isEmpty);
        expect(session.sent, isEmpty);

        expect(await outbox.submit(id, content, l), isA<Accepted>());
        expect(session.sent, [('new', 'id2', Track.omemo)]);
      },
    );
  });

  test(
    'an ambiguous local row keeps its queue entry and attachment payload',
    () async {
      final session = _Session();
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.conversationsDao.setTrackOverride(id, Track.omemo);
      for (final status in [
        MessageSendStatus.waiting,
        MessageSendStatus.unsend,
      ]) {
        session.status = ConnectionStatus.disconnected;
        session.outboxReady = false;
        await outbox.submit(
          id,
          AttachmentContent([9, status], fileName: 'a.txt'),
          l,
        );
        await outbox.submit(id, const TextContent('after'), l);
        final entries = (await db.outboxDao.pending(id));
        final token = entries.first.token;
        await db.messagesDao.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: id,
            sender: 'me',
            body: 'a.txt',
            incoming: false,
            stanzaId: Value(token),
            sendStatus: Value(status),
          ),
          localPath: 'local:a.txt',
        );
        session.status = ConnectionStatus.connected;
        session.outboxReady = true;
        await outbox.drain();
        expect(session.sent, isEmpty);
        expect((await db.outboxDao.pending(id)), hasLength(2));
        expect(await db.outboxDao.queuedFile(id, token), [9, status]);
        expect(
          (await db.messagesDao.messageWithStanzaId(id, token))?.sendStatus,
          status,
        );
        await db.customStatement(
          'DELETE FROM messages WHERE chat_jid=? AND stanza_id=?',
          [id, token],
        );
        await db.outboxDao.clearOutbox(id);
      }
    },
  );

  test(
    'a failed row with retained bytes and route owns the queued payload',
    () async {
      final session = _Session();
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.conversationsDao.upsertChat(id, isGroup: true, mucNick: 'me');
      await outbox.submit(
        id,
        AttachmentContent([7, 8], fileName: 'secret.txt'),
        l,
        privateRecipient: (
          room: id,
          nick: 'alice',
          identity: 'jid:alice@example.org',
        ).encode(),
      );
      final entry = (await db.outboxDao.pending(id)).single;
      final token = entry.token;
      final route = entry.pm!;
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'secret.txt',
          incoming: false,
          stanzaId: Value(token),
          sendStatus: const Value(MessageSendStatus.sendFailed),
          mediaName: const Value('secret.txt'),
          mediaMime: const Value('text/plain'),
          mucRoute: Value(route),
        ),
        localPath: 'local:secret.txt',
      );
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent, isEmpty);
      expect(await db.outboxDao.hasPending(id), isFalse);
      expect(await db.outboxDao.queuedFile(id, token), isNull);
      final row = (await db.messagesDao.messageWithStanzaId(id, token))!;
      expect(row.sendStatus, MessageSendStatus.sendFailed);
      expect(
        (await db.downloadsDao.path(row.downloadKey))!,
        'local:secret.txt',
      );
      expect(row.mediaName, 'secret.txt');
      expect(row.mucRoute, route);
    },
  );

  test(
    'a failed row missing bytes or with another route keeps the queued payload',
    () async {
      final session = _Session();
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.conversationsDao.setTrackOverride(id, Track.omemo);
      await outbox.submit(id, AttachmentContent([4, 5], fileName: 'a.txt'), l);
      final direct = (await db.outboxDao.pending(id)).single;
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'a.txt',
          incoming: false,
          stanzaId: Value(direct.token),
          sendStatus: const Value(MessageSendStatus.sendFailed),
        ),
      );
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent, isEmpty);
      expect(await db.outboxDao.hasPending(id), isTrue);
      expect(await db.outboxDao.queuedFile(id, direct.token), [4, 5]);
      await db.customStatement(
        'DELETE FROM messages WHERE chat_jid=? AND stanza_id=?',
        [id, direct.token],
      );
      await db.outboxDao.clearOutbox(id);

      await db.conversationsDao.upsertChat(id, isGroup: true, mucNick: 'me');
      session.status = ConnectionStatus.disconnected;
      session.outboxReady = false;
      await outbox.submit(
        id,
        AttachmentContent([6, 7], fileName: 'secret.txt'),
        l,
        privateRecipient: (
          room: id,
          nick: 'alice',
          identity: 'jid:alice@example.org',
        ).encode(),
      );
      final private = (await db.outboxDao.pending(id)).single;
      expect(private.pm, isNot(publicRoomRoute));
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'secret.txt',
          incoming: false,
          stanzaId: Value(private.token),
          sendStatus: const Value(MessageSendStatus.sendFailed),
          mediaName: const Value('secret.txt'),
          mucRoute: const Value(publicRoomRoute),
        ),
        localPath: 'local:secret.txt',
      );
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent, isEmpty);
      expect(await db.outboxDao.hasPending(id), isTrue);
      expect(await db.outboxDao.queuedFile(id, private.token), [6, 7]);
    },
  );

  test(
    'a failed sticker row without local bytes keeps the queued sticker',
    () async {
      final session = _Session();
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.conversationsDao.upsertChat(id, isGroup: true, mucNick: 'me');
      await outbox.submit(
        id,
        StickerContent(
          OutgoingSticker(
            Uint8List.fromList([1, 2, 3]),
            asImage: false,
            resourceId: 42,
          ),
        ),
        l,
      );
      final entry = (await db.outboxDao.pending(id)).single;
      final token = entry.token;
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'favorite',
          incoming: false,
          stanzaId: Value(token),
          sendStatus: const Value(MessageSendStatus.sendFailed),
          mediaUrl: const Value('https://example.org/file'),
          mucRoute: const Value(publicRoomRoute),
        ),
      );
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent, isEmpty);
      expect(await db.outboxDao.hasPending(id), isTrue);
      expect(await db.outboxDao.queuedFile(id, token), [1, 2, 3]);
    },
  );

  test(
    'discarding a failed row also removes its queued copy and file',
    () async {
      final session = _Session();
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.conversationsDao.setTrackOverride(id, Track.omemo);
      await outbox.submit(id, AttachmentContent([1, 2], fileName: 'a.txt'), l);
      await outbox.submit(id, const TextContent('stays'), l);
      final entries = (await db.outboxDao.pending(id));
      final discarded = entries.first.token;
      final row = await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'a.txt',
          incoming: false,
          stanzaId: Value(discarded),
          sendStatus: const Value(MessageSendStatus.sendFailed),
        ),
        localPath: 'local:a.txt',
      );
      expect((await db.messagesDao.discardFailed(row, id)).count, 1);
      expect(await db.messagesDao.messageWithStanzaId(id, discarded), isNull);
      expect(await db.outboxDao.queuedFile(id, discarded), isNull);
      final remaining = (await db.outboxDao.pending(id));
      expect(remaining.map((e) => e.token), [entries.last.token]);
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent.map((e) => e.$1), ['stays']);
    },
  );

  test(
    'a queued failure without a durable row keeps the queue entry',
    () async {
      final session = _Session();
      final outbox = Outbox(XmppDelivery(session, db), db);
      addTearDown(outbox.close);
      final l = lookupAppLocalizations(const Locale('en'));
      await db.conversationsDao.setTrackOverride(id, Track.omemo);
      await outbox.submit(id, const TextContent('keep'), l);
      session.sendResult = const ChatSendResult(
        queued: true,
        failureReason: 'row gone',
      );
      session.status = ConnectionStatus.connected;
      session.outboxReady = true;
      await outbox.drain();
      expect(session.sent, isEmpty);
      expect((await db.outboxDao.pending(id)).map((e) => e.body), ['keep']);
      session.sendResult = null;
      await outbox.drain();
      expect(session.sent.map((e) => e.$1), ['keep']);
      expect(await db.outboxDao.hasPending(id), isFalse);
    },
  );
}
