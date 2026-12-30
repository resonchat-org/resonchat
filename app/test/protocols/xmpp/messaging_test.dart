// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/media/http_files.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';
import 'package:resonchat/protocols/xmpp/timeline.dart';

class _Files extends Fake implements HttpFileService {
  @override
  Future<CachedMedia> cacheLocalBytes(
    Uint8List bytes, {
    String? preferredName,
  }) async => const CachedMedia('local');
  @override
  Future<UploadedFile> uploadBytes(
    Uint8List clear, {
    required String fileName,
    required bool encrypt,
    bool opaque = false,
    String? mimeOverride,
    void Function(int sent, int total)? onProgress,
  }) async => UploadedFile(
    shareUrl: 'https://example.org/file',
    mime: 'text/plain',
    fileName: fileName,
    size: clear.length,
    encrypted: encrypt,
  );
}

class _Service extends Fake implements XmppService {
  @override
  final httpFiles = _Files();
  final threads = <(String?, String?)>[];
  @override
  Set<String> blockedJids = {};
  Completer<void>? pending;
  final corrections = <(String, String, Track, String?)>[];
  final replies = <(String?, String?, String?)>[];
  ReviewTrustFn? trustCallback;
  bool needsReview = false;
  @override
  Future<List<String>?> prepareEncryptedSend(
    String target,
    Track track, {
    required bool group,
    ReviewTrustFn? review,
    bool warmOnly = false,
  }) async {
    if (needsReview &&
        (review == null ||
            !await review(
              SendReview(track: track, members: [target], group: group),
            ))) {
      return null;
    }
    return [target];
  }

  var trackResolutions = 0;
  @override
  Future<TrackResolution> resolveDirectTrack(JID to, Track requested) async {
    trackResolutions++;
    throw StateError('PQ sends must reach the encryptor without preflight');
  }

  @override
  Future<SendOutcome> sendOnTrack(
    JID to,
    String body, {
    required Track track,
    bool requestReceipt = true,
    String? replyTo,
    String? quoteBody,
    String? quoteAuthor,
    String? oobUrl,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    String messageType = 'chat',
    StickerSendShape? sticker,
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
    ReviewTrustFn? onTrustRequired,
  }) async {
    threads.add((threadId, threadParent));
    corrections.add((to.toString(), messageType, track, correctionId));
    replies.add((replyTo, quoteBody, originId));
    trustCallback = onTrustRequired;
    await pending?.future;
    return SendOutcome(stanzaId: 'new', track: track);
  }
}

class _Session extends Fake implements XmppSession {
  @override
  final _Service xmpp = _Service();
  @override
  late AppDatabase db;
  @override
  late final messages = XmppMessageStore(db);
}

void main() {
  const id = 'alice@example.org';
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.upsertChat(id);
  });
  tearDown(() => db.close());

  test(
    'attachment keeps its thread and parent on first send and retry',
    () async {
      final session = _Session()..db = db;
      final l = lookupAppLocalizations(const Locale('en'));
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'file-1',
          pinnedTrack: Track.omemo,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({required contact, required alternative}) =>
                fail('downgrade'),
          ),
        ),
      );
      final result = await service.sendAttachmentBytes(
        [1],
        fileName: 'a.txt',
        threadId: 'topic',
        threadParent: 'parent',
        progress: (_, _, _) {},
        l10n: l,
      );
      expect(result.sent, isTrue, reason: result.error);
      await db.updateSendStatus(id, 'file-1', MessageSendStatus.sendFailed);
      final row = await db.messageWithStanzaId(id, 'file-1');
      expect(await service.retry(mapXmppMessage(row!), l), isTrue);
      expect(session.xmpp.threads, List.filled(2, ('topic', 'parent')));
    },
  );

  test(
    'first send and retry keep the reply target, quote and origin id',
    () async {
      final session = _Session()..db = db;
      final l10n = lookupAppLocalizations(const Locale('en'));
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'reply-1',
          pinnedTrack: Track.pqOmemo,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({required contact, required alternative}) =>
                fail('downgrade'),
          ),
        ),
      );
      final result = await service.sendText(
        'answer',
        l10n: l10n,
        onQueued: () {},
        reply: (id: 'original', body: 'question', author: 'Alice'),
      );
      expect(result.sent, isTrue);
      await db.updateSendStatus(id, 'reply-1', MessageSendStatus.sendFailed);
      final row = await db.messageWithStanzaId(id, 'reply-1');
      expect(await service.retry(mapXmppMessage(row!), l10n), isTrue);
      expect(
        session.xmpp.replies,
        List.filled(2, ('original', 'question', 'reply-1')),
      );
    },
  );

  for (final track in [Track.omemo, Track.pqOmemo]) {
    test(
      'cancelled or unattended ${track.name} review keeps the draft and queue',
      () async {
        final session = _Session()..db = db;
        session.xmpp.needsReview = true;
        await db.setDraft(id, '  unsent  ');
        for (final background in [false, true]) {
          final service = XmppMessaging(
            session,
            id,
            XmppSendOptions(
              originId: 'pending',
              pinnedTrack: track,
              confirm: ChatTrackConfirm(
                confirmPlaintext: ({required contact, required alternative}) =>
                    fail('downgrade'),
                reviewTrust: background ? null : (_) async => false,
              ),
            ),
          );
          final result = await service.sendText(
            'unsent',
            l10n: lookupAppLocalizations(const Locale('en')),
            submittedDraft: '  unsent  ',
            onQueued: () => fail('queued before approval'),
          );
          expect(result.sent || result.queued, isFalse);
          expect(await db.messageWithStanzaId(id, 'pending'), isNull);
          expect(await db.draft(id), '  unsent  ');
          expect(session.xmpp.corrections, isEmpty);
        }
      },
    );
  }

  test(
    'reopening a chat during handoff shows only the pending bubble',
    () async {
      final session = _Session()..db = db;
      final pending = session.xmpp.pending = Completer<void>();
      await db.acknowledgePlaintext(id);
      const draft = '  original draft  ';
      await db.setDraft(id, draft);
      var disposed = false;
      final finish = db.beginDraftHandoff(id);
      final reopened = db.draft(id);
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'pending',
          isDisposed: () => disposed,
          pinnedTrack: Track.none,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({
              required contact,
              required alternative,
            }) async => false,
          ),
        ),
      );
      final sending = service.sendText(
        'cleaned',
        l10n: lookupAppLocalizations(const Locale('en')),
        onQueued: () {
          disposed = true;
          finish();
        },
        submittedDraft: draft,
      );
      expect(await reopened, isNull);
      final row = await db.messageWithStanzaId(id, 'pending');
      expect(row?.body, 'cleaned');
      expect(row?.sendStatus, MessageSendStatus.waiting);
      await db.setDraft(id, draft);
      pending.complete();
      expect((await sending).sent, isTrue);
      expect(
        (await db.messageWithStanzaId(id, 'pending'))?.sendStatus,
        MessageSendStatus.send,
      );
      expect(await db.draft(id), draft);
    },
  );

  test(
    'cancelling a prompt removes the placeholder and restores the raw draft',
    () async {
      final session = _Session()..db = db;
      const draft = '  original  ';
      await db.setDraft(id, draft);
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'cancelled',
          pinnedTrack: Track.none,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({required contact, required alternative}) async {
              expect(await db.draft(id), isNull);
              expect(await db.messageWithStanzaId(id, 'cancelled'), isNotNull);
              return false;
            },
          ),
        ),
      );
      final result = await service.sendText(
        'cleaned',
        l10n: lookupAppLocalizations(const Locale('en')),
        submittedDraft: draft,
        onQueued: () {},
      );
      expect(result.queued, isFalse);
      expect(await db.draft(id), draft);
      expect(await db.messageWithStanzaId(id, 'cancelled'), isNull);
    },
  );

  test(
    'PQ text sends reach the encryptor without a capability preflight',
    () async {
      final session = _Session()..db = db;
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'pq-text',
          pinnedTrack: Track.pqOmemo,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({
              required contact,
              required alternative,
            }) async => false,
          ),
        ),
      );

      final result = await service.sendText(
        'hello',
        l10n: lookupAppLocalizations(const Locale('en')),
        onQueued: () {},
      );

      expect(result.sent, isTrue);
      expect(session.xmpp.trackResolutions, 0);
      expect(session.xmpp.corrections, [
        ('alice@example.org', 'chat', Track.pqOmemo, null),
      ]);
    },
  );

  test('PQ text reviews the pinned track before the local echo', () async {
    final session = _Session()..db = db;
    session.xmpp.needsReview = true;
    var reviews = 0;
    final service = XmppMessaging(
      session,
      id,
      XmppSendOptions(
        originId: 'pq-trust',
        pinnedTrack: Track.pqOmemo,
        confirm: ChatTrackConfirm(
          confirmPlaintext: ({required contact, required alternative}) async =>
              false,
          reviewTrust: (review) async {
            expect(review.track, Track.pqOmemo);
            expect(await db.messageWithStanzaId(id, 'pq-trust'), isNull);
            reviews++;
            return true;
          },
        ),
      ),
    );

    final result = await service.sendText(
      'hello',
      l10n: lookupAppLocalizations(const Locale('en')),
      onQueued: () {},
    );

    expect(result.sent, isTrue);
    expect(session.xmpp.trustCallback, isNotNull);
    expect(reviews, 1);
  });

  test('only plaintext-only rooms bypass the downgrade prompt', () async {
    final session = _Session()..db = db;
    var prompts = 0;
    XmppMessaging room(bool encryptable) => XmppMessaging(
      session,
      id,
      XmppSendOptions(
        isGroup: true,
        mucEncryptable: encryptable,
        confirm: ChatTrackConfirm(
          confirmPlaintext: ({required contact, required alternative}) async {
            prompts++;
            return false;
          },
        ),
      ),
    );
    for (final track in Track.values) {
      expect(await room(false).resolveTrackForSend(track), Track.none);
    }
    expect(prompts, 0);
    expect(await db.plaintextAcknowledged(id), isFalse);
    expect(await room(true).resolveTrackForSend(Track.none), isNull);
    expect(prompts, 1);
  });

  test('edits retain the room, private recipient and original track', () async {
    final session = _Session()..db = db;
    await db.upsertChat(id, isGroup: true, mucNick: 'me');
    await db.acknowledgePlaintext(id);
    final service = XmppMessaging(
      session,
      id,
      XmppSendOptions(
        isGroup: true,
        mucEncryptable: true,
        mucPmNick: 'different',
        confirm: ChatTrackConfirm(
          confirmPlaintext: ({required contact, required alternative}) async =>
              false,
        ),
      ),
    );
    for (final track in Track.values) {
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'old',
          incoming: false,
          sendStatus: const Value(MessageSendStatus.send),
          stanzaId: Value(track.name),
          encMode: Value(track.stored),
        ),
        privateRecipient: track == Track.none ? 'original' : null,
      );
      expect(
        await service.submitCorrection(
          track.name,
          'new',
          l10n: lookupAppLocalizations(const Locale('en')),
        ),
        isNull,
      );
      expect(session.xmpp.corrections.last, (
        track == Track.none ? '$id/original' : id,
        track == Track.none ? 'chat' : 'groupchat',
        track,
        track.name,
      ));
      expect((await db.messageWithStanzaId(id, track.name))!.body, 'new');
    }
  });

  test(
    'private recipient survives a failed send until the row is discarded',
    () async {
      await XmppMessageStore(db).insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'private',
          incoming: false,
          stanzaId: const Value('private'),
          sendStatus: const Value(MessageSendStatus.sendFailed),
        ),
        privateRecipient: 'alice',
      );
      final row = (await db.messageWithStanzaId(id, 'private'))!;
      expect(await db.metaValue('pm:private'), 'alice');
      expect((await db.discardFailed(row.id, 'elsewhere')).count, 0);
      expect((await db.discardFailed(row.id, id)).count, 1);
      expect(await db.metaValue('pm:private'), isNull);
    },
  );
}
