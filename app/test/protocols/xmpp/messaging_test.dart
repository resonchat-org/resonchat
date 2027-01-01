// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/media/http_files.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/muc/room_membership.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';
import 'package:resonchat/protocols/xmpp/timeline.dart';

class _Files extends Fake implements HttpFileService {
  final uploads = <(String, Uint8List)>[];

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
  }) async {
    uploads.add((fileName, Uint8List.fromList(clear)));
    return UploadedFile(
      shareUrl: 'https://example.org/file',
      mime: 'text/plain',
      fileName: fileName,
      size: clear.length,
      encrypted: encrypt,
    );
  }
}

class _Membership extends Fake implements RoomMembership {
  @override
  Future<RoomRecipient?> privateRecipient(String bare, String nick) async =>
      (room: bare, nick: nick, identity: 'jid:$nick@example.org');
}

class _Service extends Fake implements XmppService {
  @override
  final membership = _Membership();
  @override
  final httpFiles = _Files();
  final threads = <(String?, String?)>[];
  @override
  Set<String> blockedJids = {};
  Completer<void>? pending;
  final corrections = <(String, String, Track, String?)>[];
  final replies = <(String?, String?, String?)>[];
  final bodies = <String>[];
  final targets = <(String, String, Track)>[];
  final recipients = <RoomRecipient?>[];
  final oobs = <String?>[];
  final stickers = <StickerSendShape?>[];
  SendOutcome? result;
  ReviewTrustFn? trustCallback;
  bool needsReview = false;
  @override
  Future<List<String>?> prepareEncryptedSend(
    String target,
    Track track, {
    required bool group,
    ReviewTrustFn? review,
    bool warmOnly = false,
    SendPreparation? preparation,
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
    RoomRecipient? privateRecipient,
    StickerSendShape? sticker,
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
    ReviewTrustFn? onTrustRequired,
    SendPreparation? preparation,
  }) async {
    threads.add((threadId, threadParent));
    bodies.add(body);
    targets.add((to.toString(), messageType, track));
    recipients.add(privateRecipient);
    oobs.add(oobUrl);
    stickers.add(sticker);
    corrections.add((to.toString(), messageType, track, correctionId));
    replies.add((replyTo, quoteBody, originId));
    trustCallback = onTrustRequired;
    await pending?.future;
    return result ?? SendOutcome(stanzaId: 'new', track: track);
  }
}

class _Session extends Fake implements XmppSession {
  @override
  final _Service xmpp = _Service();
  @override
  late AccountDatabase db;
  @override
  late final messages = XmppMessageStore(db);
}

Future<String> _cacheMedia(Uint8List bytes, String name) async {
  final dir = await Directory.systemTemp.createTemp();
  addTearDown(() => dir.delete(recursive: true));
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => dir.path);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return mediaStore.writeBytes(bytes, name);
}

List<int> _stickerPng() {
  List<int> chunk(String type, List<int> data) => <int>[
    (data.length >> 24) & 0xFF,
    (data.length >> 16) & 0xFF,
    (data.length >> 8) & 0xFF,
    data.length & 0xFF,
    ...type.codeUnits,
    ...data,
    0,
    0,
    0,
    0,
  ];
  return <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    ...chunk('IHDR', List<int>.filled(13, 0)),
    ...chunk('IDAT', <int>[0x78, 0x9C]),
    ...chunk('IEND', const <int>[]),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = 'alice@example.org';
  late AccountDatabase db;
  setUp(() async {
    db = AccountDatabase(NativeDatabase.memory());
    await db.conversationsDao.upsertChat(id);
  });
  tearDown(() => db.close());

  test(
    'a legacy translation target does not block sending or change retry text',
    () async {
      await db
          .into(db.chatTranslateSettings)
          .insert(
            ChatTranslateSettingsCompanion.insert(chatJid: id, lang: 'en'),
          );
      const draft = '  你好  ';
      await db.draftsDao.setDraft(id, draft);
      final session = _Session()..db = db;
      final l10n = lookupAppLocalizations(const Locale('en'));
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'original-text',
          pinnedTrack: Track.pqOmemo,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({required contact, required alternative}) =>
                fail('downgrade'),
          ),
        ),
      );
      var queues = 0;
      session.xmpp.result = const SendOutcome(
        stanzaId: null,
        track: Track.pqOmemo,
      );
      final failed = await service.sendText(
        draft,
        l10n: l10n,
        submittedDraft: draft,
        onQueued: () => queues++,
      );
      expect(failed.queued, isTrue);
      expect(failed.sent, isFalse);
      expect(queues, 1);
      expect(await db.draftsDao.draft(id), isNull);
      final row = (await db.messagesDao.messageWithStanzaId(
        id,
        'original-text',
      ))!;
      expect(row.body, '你好');
      expect(
        await db.translationsDao.watchMessageTranslations(id).first,
        isEmpty,
      );
      session.xmpp.result = null;
      expect(await service.retry(mapXmppMessage(row), l10n), isTrue);
      expect(session.xmpp.bodies, ['你好', '你好']);
    },
  );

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
      await db.messagesDao.updateSendStatus(
        id,
        'file-1',
        MessageSendStatus.sendFailed,
      );
      final row = await db.messagesDao.messageWithStanzaId(id, 'file-1');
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
      await db.messagesDao.updateSendStatus(
        id,
        'reply-1',
        MessageSendStatus.sendFailed,
      );
      final row = await db.messagesDao.messageWithStanzaId(id, 'reply-1');
      expect(await service.retry(mapXmppMessage(row!), l10n), isTrue);
      expect(
        session.xmpp.replies,
        List.filled(2, ('original', 'question', 'reply-1')),
      );
    },
  );

  test(
    'recovered waiting and failed attachments retry with retained local bytes',
    () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final path = await _cacheMedia(bytes, 'a.txt');
      final session = _Session()..db = db;
      final l = lookupAppLocalizations(const Locale('en'));
      for (final (name, status) in [
        ('waiting-file', MessageSendStatus.waiting),
        ('failed-file', MessageSendStatus.sendFailed),
      ]) {
        await XmppMessageStore(db).insertMessage(
          MessagesCompanion.insert(
            chatJid: id,
            sender: 'me',
            body: 'a.txt',
            incoming: false,
            stanzaId: Value(name),
            sendStatus: Value(status),
            encMode: Value(Track.omemo.stored),
            mediaName: const Value('a.txt'),
            mediaMime: const Value('text/plain'),
            localPath: Value(path),
            threadId: const Value('topic'),
            threadParent: const Value('parent'),
          ),
        );
      }
      expect(await db.messagesDao.failInterruptedSends(), 1);
      for (final name in ['waiting-file', 'failed-file']) {
        final row = (await db.messagesDao.messageWithStanzaId(id, name))!;
        expect(row.sendStatus, MessageSendStatus.sendFailed);
        final service = XmppMessaging(
          session,
          id,
          XmppSendOptions(
            confirm: ChatTrackConfirm(
              confirmPlaintext: ({
                required contact,
                required alternative,
              }) async => fail('downgrade'),
            ),
          ),
        );
        expect(await service.retry(mapXmppMessage(row), l), isTrue);
      }
      final files = session.xmpp.httpFiles as _Files;
      expect(files.uploads, hasLength(2));
      for (final (name, clear) in files.uploads) {
        expect(name, 'a.txt');
        expect(clear, bytes);
      }
      expect(session.xmpp.targets, List.filled(2, (id, 'chat', Track.omemo)));
      expect(session.xmpp.oobs, List.filled(2, 'https://example.org/file'));
      expect(session.xmpp.threads, List.filled(2, ('topic', 'parent')));
      for (final name in ['waiting-file', 'failed-file']) {
        final row = (await db.messagesDao.messageWithStanzaId(id, name))!;
        expect(row.sendStatus, MessageSendStatus.send);
        expect(row.body, 'https://example.org/file');
        expect(row.mediaUrl, 'https://example.org/file');
      }
    },
  );

  test(
    'a recovered sticker row retries with its original metadata and bytes',
    () async {
      final bytes = Uint8List.fromList(_stickerPng());
      final hash = await stickerSha256Base64(bytes);
      final meta = StickerMessageMeta(
        algorithm: 'sha-256',
        hashValue: hash,
        mediaType: 'image/png',
        description: '😘',
        size: bytes.length,
        width: 128,
        height: 128,
      );
      final path = await _cacheMedia(bytes, 'sticker.png');
      final session = _Session()..db = db;
      final l = lookupAppLocalizations(const Locale('en'));
      await XmppMessageStore(db).insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: meta.description,
          incoming: false,
          stanzaId: const Value('waiting-sticker'),
          sendStatus: const Value(MessageSendStatus.waiting),
          encMode: Value(Track.omemo.stored),
          mediaName: Value(meta.encode()),
          mediaMime: const Value('image/png'),
          localPath: Value(path),
        ),
      );
      expect(await db.messagesDao.failInterruptedSends(), 1);
      final row = (await db.messagesDao.messageWithStanzaId(
        id,
        'waiting-sticker',
      ))!;
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({
              required contact,
              required alternative,
            }) async => fail('downgrade'),
          ),
        ),
      );
      expect(await service.retry(mapXmppMessage(row), l), isTrue);
      expect(session.xmpp.stickers.single, isNotNull);
      expect(session.xmpp.stickers.single!.cleartextBody, '😘');
      expect(session.xmpp.bodies.single, '😘');
      expect(session.xmpp.oobs.single, 'https://example.org/file');
      final files = session.xmpp.httpFiles as _Files;
      expect(files.uploads.single.$1, meta.encode());
      expect(files.uploads.single.$2, bytes);
      final done = (await db.messagesDao.messageWithStanzaId(
        id,
        'waiting-sticker',
      ))!;
      expect(done.sendStatus, MessageSendStatus.send);
      expect(done.mediaUrl, 'https://example.org/file');
      expect(StickerMessageMeta.parse(done.mediaName)?.hashValue, hash);
    },
  );

  test(
    'a failed group private message retry keeps its recipient and route',
    () async {
      const recipient = (
        room: id,
        nick: 'alice',
        identity: 'jid:alice@example.org',
      );
      await db.conversationsDao.upsertChat(id, isGroup: true, mucNick: 'me');
      await XmppMessageStore(db).insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'for alice',
          incoming: false,
          stanzaId: const Value('failed-pm'),
          sendStatus: const Value(MessageSendStatus.sendFailed),
          encMode: Value(Track.none.stored),
        ),
        privateRecipient: recipient,
      );
      final row = (await db.messagesDao.messageWithStanzaId(id, 'failed-pm'))!;
      expect(row.privateRecipient, recipient);
      final session = _Session()..db = db;
      final l = lookupAppLocalizations(const Locale('en'));
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          isGroup: true,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({
              required contact,
              required alternative,
            }) async => fail('downgrade'),
          ),
        ),
      );
      expect(await service.retry(mapXmppMessage(row), l), isTrue);
      expect(session.xmpp.targets.single, ('$id/alice', 'chat', Track.none));
      expect(session.xmpp.recipients.single, recipient);
      expect(session.xmpp.bodies.single, 'for alice');
      expect(
        (await db.messagesDao.messageWithStanzaId(id, 'failed-pm'))?.sendStatus,
        MessageSendStatus.send,
      );
    },
  );

  for (final track in [Track.omemo, Track.pqOmemo]) {
    test(
      'cancelled or unattended ${track.name} review keeps the draft and queue',
      () async {
        final session = _Session()..db = db;
        session.xmpp.needsReview = true;
        await db.draftsDao.setDraft(id, '  unsent  ');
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
          expect(
            await db.messagesDao.messageWithStanzaId(id, 'pending'),
            isNull,
          );
          expect(await db.draftsDao.draft(id), '  unsent  ');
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
      await db.conversationsDao.acknowledgePlaintext(id);
      const draft = '  original draft  ';
      await db.draftsDao.setDraft(id, draft);
      var disposed = false;
      final finish = db.draftsDao.beginDraftHandoff(id);
      final reopened = db.draftsDao.draft(id);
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
      final handed = await db.messagesDao
          .watchMessages(id)
          .firstWhere(
            (rows) => rows.single.sendStatus == MessageSendStatus.unsend,
          );
      expect(handed.single.body, 'cleaned');
      await db.draftsDao.setDraft(id, draft);
      pending.complete();
      expect((await sending).sent, isTrue);
      expect(
        (await db.messagesDao.messageWithStanzaId(id, 'pending'))?.sendStatus,
        MessageSendStatus.send,
      );
      expect(await db.draftsDao.draft(id), draft);
    },
  );

  test(
    'plaintext confirmation precedes draft consumption and echo creation',
    () async {
      final session = _Session()..db = db;
      const draft = '  original  ';
      await db.draftsDao.setDraft(id, draft);
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'cancelled',
          pinnedTrack: Track.none,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({required contact, required alternative}) async {
              expect(await db.draftsDao.draft(id), draft);
              expect(
                await db.messagesDao.messageWithStanzaId(id, 'cancelled'),
                isNull,
              );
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
      expect(await db.draftsDao.draft(id), draft);
      expect(await db.messagesDao.messageWithStanzaId(id, 'cancelled'), isNull);
    },
  );

  test(
    'blocked send marks the handed row failed without confirmation',
    () async {
      final session = _Session()..db = db;
      session.xmpp.result = SendOutcome(
        stanzaId: null,
        track: Track.omemo,
        blocked: TrackBlocked.unknownPeers,
      );
      final result =
          await XmppMessaging(
            session,
            id,
            XmppSendOptions(
              originId: 'blocked',
              pinnedTrack: Track.omemo,
              confirm: ChatTrackConfirm(
                confirmPlaintext: ({
                  required contact,
                  required alternative,
                }) async => false,
              ),
            ),
          ).sendText(
            'not sent',
            l10n: lookupAppLocalizations(const Locale('en')),
            onQueued: () {},
          );
      expect(result.sent, isFalse);
      final row = await db.messagesDao.messageWithStanzaId(id, 'blocked');
      expect(row?.sendStatus, MessageSendStatus.sendFailed);
      expect(row?.deliveryError, isNotEmpty);
    },
  );

  test(
    'retry reuses the origin id while moving failed through unsend to sent',
    () async {
      final session = _Session()..db = db;
      final l = lookupAppLocalizations(const Locale('en'));
      final service = XmppMessaging(
        session,
        id,
        XmppSendOptions(
          originId: 'retry-status',
          pinnedTrack: Track.omemo,
          confirm: ChatTrackConfirm(
            confirmPlaintext: ({
              required contact,
              required alternative,
            }) async => false,
          ),
        ),
      );
      expect(
        (await service.sendText('first', l10n: l, onQueued: () {})).sent,
        isTrue,
      );
      await db.messagesDao.updateSendStatus(
        id,
        'retry-status',
        MessageSendStatus.sendFailed,
        deliveryError: 'refused',
      );
      final failed = await db.messagesDao.messageWithStanzaId(
        id,
        'retry-status',
      );
      final pending = session.xmpp.pending = Completer<void>();
      final watching = db.messagesDao
          .watchMessages(id)
          .firstWhere(
            (rows) => rows.single.sendStatus == MessageSendStatus.unsend,
          );
      final retrying = service.retry(mapXmppMessage(failed!), l);
      await watching;
      pending.complete();
      expect(await retrying, isTrue);
      final row = await db.messagesDao.messageWithStanzaId(id, 'retry-status');
      expect(row?.sendStatus, MessageSendStatus.send);
      expect(row?.deliveryError, isEmpty);
      expect(session.xmpp.replies.last, (null, null, 'retry-status'));
    },
  );

  test(
    'manual retry is refused while the row is still handed to stream',
    () async {
      final session = _Session()..db = db;
      await XmppMessageStore(db).insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'in flight',
          incoming: false,
          stanzaId: const Value('handed'),
          sendStatus: const Value(MessageSendStatus.unsend),
        ),
      );
      final row = await db.messagesDao.messageWithStanzaId(id, 'handed');
      final service = XmppMessaging(session, id, const XmppSendOptions());
      expect(
        await service.retry(
          mapXmppMessage(row!),
          lookupAppLocalizations(const Locale('en')),
        ),
        isFalse,
      );
      expect(session.xmpp.replies, isEmpty);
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
            expect(
              await db.messagesDao.messageWithStanzaId(id, 'pq-trust'),
              isNull,
            );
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
    expect(session.xmpp.trustCallback, isNull);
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
    expect(await db.conversationsDao.plaintextAcknowledged(id), isFalse);
    expect(await room(true).resolveTrackForSend(Track.none), isNull);
    expect(prompts, 1);
  });

  test('edits retain the room, private recipient and original track', () async {
    final session = _Session()..db = db;
    await db.conversationsDao.upsertChat(
      id,
      isGroup: true,
      mucNick: 'me',
      mucPrivateNonAnonymous: true,
    );
    await db.conversationsDao.acknowledgePlaintext(id);
    final service = XmppMessaging(
      session,
      id,
      XmppSendOptions(
        isGroup: true,
        mucEncryptable: true,
        privateRecipient: await session.xmpp.membership.privateRecipient(
          id,
          'different',
        ),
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
        privateRecipient: track == Track.none
            ? await session.xmpp.membership.privateRecipient(id, 'original')
            : null,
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
      expect(
        (await db.messagesDao.messageWithStanzaId(id, track.name))!.body,
        'new',
      );
    }
    // The open page still describes an encryptable room after a policy change.
    await db.conversationsDao.upsertChat(id, mucPrivateNonAnonymous: false);
    final count = session.xmpp.corrections.length;
    expect(
      await service.submitCorrection(
        Track.omemo.name,
        'again',
        l10n: lookupAppLocalizations(const Locale('en')),
      ),
      isNotNull,
    );
    expect(session.xmpp.corrections, hasLength(count));
  });

  test(
    'private recipient survives a failed send until the row is discarded',
    () async {
      await db.conversationsDao.upsertChat(id, isGroup: true, mucNick: 'me');
      const target = (
        room: id,
        nick: 'alice',
        identity: 'jid:alice@example.org',
      );
      await XmppMessageStore(db).insertMessage(
        MessagesCompanion.insert(
          chatJid: id,
          sender: 'me',
          body: 'private',
          incoming: false,
          stanzaId: const Value('private'),
          sendStatus: const Value(MessageSendStatus.sendFailed),
        ),
        privateRecipient: target,
      );
      final row = (await db.messagesDao.messageWithStanzaId(id, 'private'))!;
      expect(row.privateRecipient, target);
      expect(
        (await db.messagesDao.discardFailed(row.id, 'elsewhere')).count,
        0,
      );
      expect((await db.messagesDao.discardFailed(row.id, id)).count, 1);
      expect(await db.messagesDao.messageWithStanzaId(id, 'private'), isNull);
    },
  );
}
