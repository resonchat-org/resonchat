// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/forwarding.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart'
    show PqDecryptedData, PqDecryptFailure;
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_mapper.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';

void main() {
  test(
    'the confirmed part of a stopped forward is stored with its attribution',
    () async {
      final db = AccountDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const chat = 'peer@example.org';
      await db.conversationsDao.upsertChat(chat);
      var calls = 0;
      final outcome = await runPlaintextForward(
        items: const [
          StanzaForwardItem(
            body: 'first',
            originChatJid: 'a@test',
            author: 'a@test',
          ),
          StanzaForwardItem(
            body: 'second',
            originChatJid: 'b@test',
            author: 'b@test',
          ),
        ],
        outerBody: 'comment',
        store: (message) => XmppMessageStore(db).storeForward(chat, message),
        send:
            ({
              required original,
              required receivedAt,
              required outerBody,
            }) async {
              if (++calls == 1) return 'confirmed';
              expect(
                await db.messagesDao.messageWithStanzaId(chat, 'confirmed'),
                isNotNull,
              );
              return null;
            },
      );
      expect(outcome.ok, isFalse);
      expect(calls, 2);
      final row = await db.messagesDao.messageWithStanzaId(chat, 'confirmed');
      expect(row?.body, 'comment');
      expect(row?.forwardBody, 'first');
      expect(row?.forwardAuthor, 'a@test');
      expect(row?.encMode, Track.none.stored);
    },
  );

  group('inbound storage is idempotent', () {
    late AccountDatabase db;
    late XmppMessageStore service;
    setUp(() {
      db = AccountDatabase(NativeDatabase.memory());
      service = XmppMessageStore(db);
    });
    tearDown(() => db.close());

    InboundMessage message({
      required String body,
      String? stanzaId = 's1',
      String from = 'peer@example.org/phone',
      Track? track,
    }) => InboundMessage(
      from: JID.fromString(from),
      body: body,
      stanzaId: stanzaId,
      track: track,
    );

    test('a late download cannot restore cleared chat history', () async {
      const chat = 'peer@example.org';
      await db.conversationsDao.upsertChat(chat);
      final id = await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: chat,
          sender: chat,
          body: 'file',
          incoming: true,
        ),
      );
      await db.messagesDao.clearChatMessages(chat);
      expect(await service.attachDownload(id, 'missing'), isNull);
      expect(await db.messagesDao.messageById(id), isNull);
    });

    for (final source in ['room', 'no sender', 'MAM']) {
      test('group history preserves the original time ($source)', () async {
        final room = JID.fromString('room@example.org');
        final stanza = Stanza.message(
          from: '$room/Alice',
          type: 'groupchat',
          children: [
            XMLNode.xmlns(
              tag: 'delay',
              xmlns: delayedDeliveryXmlns,
              attributes: {
                if (source != 'no sender') 'from': room.toString(),
                'stamp': '2024-01-02T10:00:00+08:00',
              },
            ),
          ],
        );
        final extensions = TypedMap<StanzaHandlerExtension>.fromList([
          MessageBodyData('history'),
          if (source == 'MAM')
            MAMData('query', DelayedDeliveryData(room, DateTime.utc(2023))),
        ]);
        final handler = DelayedDeliveryManager()
            .getIncomingStanzaHandlers()
            .single;
        final state = await handler.callback(
          stanza,
          StanzaHandlerData(false, false, stanza, extensions),
        );
        final inbound = inboundFromMessageEvent(
          MessageEvent(
            JID.fromString(stanza.from!),
            null,
            false,
            state.extensions,
            type: 'groupchat',
            id: 'history',
          ),
          roomStableIds: const {},
        )!;
        expect(await service.storeInbound(inbound), InboundResult.silent);
        final rows = await db.messagesDao.watchMessages(room.toString()).first;
        expect(
          rows.single.timestamp.toUtc(),
          source == 'MAM' ? DateTime.utc(2023) : DateTime.utc(2024, 1, 2, 2),
        );
      });
    }

    InboundMessage delayedChat(DateTime at, {String? edit}) =>
        inboundFromMessageEvent(
          MessageEvent(
            JID.fromString('peer@example.org/phone'),
            null,
            false,
            TypedMap<StanzaHandlerExtension>.fromList([
              MessageBodyData(edit ?? 'original'),
              DelayedMessage(at),
              if (edit != null) const LastMessageCorrectionData('original'),
            ]),
            type: 'chat',
            id: edit ?? 'original',
          ),
          roomStableIds: const {},
        )!;

    test(
      'offline chats retain their time and older edits cannot win',
      () async {
        final original = delayedChat(DateTime.utc(2024));
        expect(original.fromArchive, isFalse);
        expect(await service.storeInbound(original), InboundResult.incoming);
        await service.storeInbound(
          delayedChat(DateTime.utc(2024, 3), edit: 'latest'),
        );
        await service.storeInbound(
          delayedChat(DateTime.utc(2024, 2), edit: 'older'),
        );
        final row =
            (await db.messagesDao.watchMessages('peer@example.org').first)
                .single;
        expect(row.timestamp.toUtc(), DateTime.utc(2024));
        expect(row.editedAt?.toUtc(), DateTime.utc(2024, 3));
        expect(row.body, 'latest');
      },
    );

    test('future delays cannot pin a chat above subsequent messages', () {
      final before = DateTime.now();
      final msg = delayedChat(before.add(const Duration(days: 1)));
      expect(msg.archiveTimestamp!.isBefore(before), isFalse);
      expect(msg.archiveTimestamp!.isAfter(DateTime.now()), isFalse);
    });

    test('an ordinary message is stored once', () async {
      await service.storeInbound(message(body: 'hello'));
      await service.storeInbound(message(body: 'hello'));

      final rows = await db.messagesDao.watchMessages('peer@example.org').first;
      expect(rows.length, 1);
      expect(rows.single.body, 'hello');
      expect(rows.single.incoming, isTrue);
    });

    test('received carbons belong to the sender, not to us', () async {
      const own = 'me@example.org';
      final result = await service.storeInbound(
        InboundMessage(
          from: JID.fromString('peer@example.org/phone'),
          to: JID.fromString('$own/desktop'),
          body: 'theirs',
          stanzaId: 'c1',
          carbonDirection: CarbonDirection.received,
        ),
        ownBare: own,
      );
      final rows = await db.messagesDao.watchMessages('peer@example.org').first;
      expect(result, InboundResult.incoming);
      expect(rows.single.incoming, isTrue);
      expect(rows.single.sender, 'peer@example.org/phone');
      expect(await db.conversationsDao.getChat(own), isNull);
    });

    test('own archived outbound lands in the peer chat as outgoing', () async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('me@example.org/phone'),
          to: JID.fromString('peer@example.org'),
          body: 'sent while offline',
          stanzaId: 'out1',
          archivePurpose: ArchivePurpose.history,
          archiveTimestamp: DateTime.utc(2024, 1, 2),
        ),
        ownBare: 'me@example.org',
      );
      final rows = await db.messagesDao.watchMessages('peer@example.org').first;
      expect(rows.length, 1);
      expect(rows.single.body, 'sent while offline');
      expect(rows.single.incoming, isFalse);
      final self = await db.messagesDao.watchMessages('me@example.org').first;
      expect(self, isEmpty);
    });

    test(
      'same id is scoped to direction, room author and PM recipient',
      () async {
        const room = 'room@conference.example.org';
        const own = 'me@example.org';
        await db.conversationsDao.upsertChat(
          room,
          isGroup: true,
          mucNick: 'Me',
        );
        final copies = [
          for (final nick in ['Alice', 'Bob', 'Me'])
            InboundMessage(
              from: JID.fromString('$room/$nick'),
              type: 'groupchat',
              stanzaId: 'shared',
              body: nick,
            ),
          for (final nick in ['Alice', 'Bob'])
            InboundMessage(
              from: JID.fromString('$own/pc'),
              to: JID.fromString('$room/$nick'),
              type: 'chat',
              stanzaId: 'shared',
              body: 'to $nick',
              carbonDirection: CarbonDirection.sent,
            ),
          for (final identity in ['id:alice', 'id:replacement'])
            InboundMessage(
              from: JID.fromString('$room/Alice'),
              privateIdentity: identity,
              type: 'chat',
              stanzaId: 'shared',
              body: identity,
            ),
        ];
        for (final msg in [...copies.reversed, ...copies]) {
          await service.storeInbound(msg, ownBare: own);
        }
        final stored = await db.messagesDao.watchMessages(room).first;
        expect(
          stored.map((m) => m.body),
          unorderedEquals(copies.map((m) => m.body)),
        );
        expect(
          await db.messagesDao.messageWithStanzaId(room, 'shared'),
          isNull,
        );
      },
    );

    test(
      'an undecryptable message stores a placeholder, never ciphertext',
      () async {
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('peer@example.org/phone'),
            body: 'unreadable payload',
            mediaUrl: 'https://example.org/file',
            stanzaId: 's2',
            encryptionError: 'no session',
          ),
        );
        final rows = await db.messagesDao
            .watchMessages('peer@example.org')
            .first;
        expect(rows.single.body, isEmpty);
        expect(rows.single.encMode, 'error');
        expect(rows.single.mediaUrl, isEmpty);
      },
    );

    test(
      'unsupported encryption never stores the plaintext fallback',
      () async {
        final event = MessageEvent(
          JID.fromString('peer@example.org/phone'),
          null,
          false,
          TypedMap<StanzaHandlerExtension>.fromList([
            ExplicitEncryptionType.openPGP,
            const MessageBodyData('fallback'),
          ]),
          id: 'foreign',
        );
        final msg = inboundFromMessageEvent(event, roomStableIds: const {})!;
        await service.storeInbound(msg);
        final row =
            (await db.messagesDao.watchMessages('peer@example.org').first)
                .single;
        expect(row.body, isEmpty);
        expect(row.encMode, 'error');
      },
    );

    InboundMessage archivedCopy({
      bool encrypted = true,
      bool pq = false,
      String from = 'peer@example.org/phone',
      String id = 'offline',
      String? originId,
      String type = 'chat',
      String body = 'opened',
      DecryptedSender? sender,
    }) => inboundFromMessageEvent(
      MessageEvent(
        JID.fromString(from),
        null,
        encrypted,
        TypedMap<StanzaHandlerExtension>.fromList([
          MAMData(
            'query',
            DelayedDeliveryData(
              JID.fromString(
                type == 'groupchat' ? 'peer@example.org' : 'me@example.org',
              ),
              DateTime.utc(2026),
            ),
          ),
          if (originId != null) StableIdData(originId, const []),
          if (encrypted && !pq) OmemoData(const {}, const {}, sender: sender),
          if (encrypted && pq) PqDecryptedData(sender: sender),
          if (!encrypted) ExplicitEncryptionType.omemo,
          MessageBodyData(body),
        ]),
        id: id,
        type: type,
      ),
      roomStableIds: const {},
    )!;

    for (final pq in [false, true]) {
      test(
        'room snapshots the actual sender key even with undecided siblings (PQ: $pq)',
        () async {
          const owner = 'alice@example.org';
          final store = FingerprintTrustStore(
            db,
            blindTrustEnabled: () async => false,
          );
          for (final (device, fp) in [(1, 'aa'), (2, 'bb')]) {
            await store.rememberDevice(
              jid: owner,
              deviceId: device,
              fingerprint: fp,
              omemo2: pq,
            );
          }
          await store.setTrust(owner, 'aa', FingerprintTrust.blind);
          final inbound = archivedCopy(
            pq: pq,
            type: 'groupchat',
            sender: (jid: owner, deviceId: 1, fingerprint: 'aa'),
          );
          await service.storeInbound(inbound);
          await store.setTrust(owner, 'aa', FingerprintTrust.verified);
          final row =
              (await db.messagesDao.watchMessages('peer@example.org').first)
                  .single;
          expect(
            EncModeToken.parse(row.encMode).security.trust,
            FingerprintTrust.blind,
          );
        },
      );

      test(
        'first received key respects account policy without activating an archived device (PQ: $pq)',
        () async {
          final store = FingerprintTrustStore(
            db,
            blindTrustEnabled: () async => false,
          );
          final messages = XmppMessageStore(db, trust: store);
          const owner = 'peer@example.org';
          await messages.storeInbound(
            archivedCopy(
              pq: pq,
              sender: (jid: owner, deviceId: 2, fingerprint: 'aa'),
            ),
          );
          final known = (await store.identity(owner, 'aa'))!;
          expect(known.active, isFalse);
          expect(known.trust, 'undecided');
          expect(known.omemo2, pq);
        },
      );
    }

    test('legacy track without a snapshot has no invented trust decision', () {
      expect(EncModeToken.omemo.security.trust, isNull);
      expect(EncModeToken.pqOmemo.security.trust, isNull);
    });

    Future<Message> failedCopy({
      Track track = Track.omemo,
      String type = 'chat',
    }) async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('peer@example.org/phone'),
          body: '',
          stanzaId: 'offline',
          type: type,
          markable: true,
          archiveTimestamp: DateTime.utc(2025),
          track: track,
          encryptionError: 'not ready',
        ),
      );
      return (await db.messagesDao.watchMessages('peer@example.org').first)
          .single;
    }

    test(
      'a decrypted MAM copy silently repairs the failed row in place',
      () async {
        final before = await failedCopy();
        expect(
          await service.storeInbound(archivedCopy()),
          InboundResult.silent,
        );
        await service.storeInbound(archivedCopy(body: 'duplicate'));
        await failedCopy();
        final row =
            (await db.messagesDao.watchMessages('peer@example.org').first)
                .single;
        expect(row.id, before.id);
        expect(row.timestamp, before.timestamp);
        expect(row.markable, isTrue);
        expect(row.sendStatus, before.sendStatus);
        expect(row.body, 'opened');
        expect(EncModeToken.parse(row.encMode).track, Track.omemo);
      },
    );

    test('an EME declaration alone cannot repair an encrypted row', () async {
      final before = await failedCopy();
      await service.storeInbound(archivedCopy(encrypted: false));
      expect(await db.messagesDao.messageById(before.id), before);
    });

    test(
      'a PQ replay uses the origin ID and local evidence even without EME',
      () async {
        final before = await failedCopy(track: Track.pqOmemo);
        await service.storeInbound(
          archivedCopy(pq: true, id: 'new-id', originId: 'offline'),
        );
        final row =
            (await db.messagesDao.watchMessages(before.chatJid).first).single;
        expect(row.id, before.id);
        expect(row.body, 'opened');
        expect(EncModeToken.parse(row.encMode).track, Track.pqOmemo);
      },
    );

    test('only SCE-opened content is marked authenticated', () {
      final pq = archivedCopy(pq: true);
      expect(pq.decrypted, isTrue);
      expect(pq.authenticated, isTrue);
      final legacy = archivedCopy();
      expect(legacy.decrypted, isTrue);
      expect(legacy.authenticated, isFalse);
    });

    test(
      'a different sender or conflicting origin ID cannot repair a row',
      () async {
        final before = await failedCopy();
        await service.storeInbound(
          archivedCopy(from: 'peer@example.org/other'),
        );
        await service.storeInbound(archivedCopy(originId: 'another-origin'));
        expect(await db.messagesDao.messageById(before.id), before);
      },
    );

    test('another encryption track cannot replace a failed row', () async {
      final before = await failedCopy(track: Track.pqOmemo);
      await service.storeInbound(archivedCopy());
      expect(await db.messagesDao.messageById(before.id), before);
    });

    for (final type in ['groupchat', 'chat']) {
      test('a room nick cannot authorize $type placeholder repair', () async {
        await db.conversationsDao.upsertChat('peer@example.org', isGroup: true);
        final before = await failedCopy(type: type);
        await service.storeInbound(archivedCopy(type: type));
        expect(await db.messagesDao.messageById(before.id), before);
      });
    }

    test('successful replay cannot restore a retracted row', () async {
      final before = await failedCopy();
      await service.markRetracted(before.chatJid, before.stanzaId);
      await service.storeInbound(archivedCopy());
      final row = (await db.messagesDao.messageById(before.id))!;
      expect(row.retracted, isTrue);
      expect(row.body, isEmpty);
      expect(row.encMode, before.encMode);
    });

    for (final (error, track) in [
      (UnknownOmemoError(), Track.omemo),
      (const PqDecryptFailure('id', 'missing key'), Track.pqOmemo),
    ]) {
      test(
        'failed $track retains the envelope without trusting or indexing it',
        () async {
          final event = MessageEvent(
            JID.fromString('peer@example.org/phone'),
            null,
            true,
            TypedMap<StanzaHandlerExtension>.fromList([
              const LastMessageCorrectionData('other'),
              const OOBData('https://example.org/file', null),
            ]),
            id: 'id',
            encryptionError: error,
          );
          final msg = inboundFromMessageEvent(event, roomStableIds: const {})!;
          expect(msg.corrects, isNull);
          expect(msg.mediaUrl, isEmpty);
          await service.storeInbound(msg);
          final row =
              (await db.messagesDao.watchMessages('peer@example.org').first)
                  .single;
          final token = EncModeToken.parse(row.encMode);
          expect(token.track, isNull);
          expect(token.security.decryptionFailed, isTrue);
          expect(token.security.scheme, track.scheme);
          expect(token.security.trust, isNull);
          expect(
            (await db.messagesDao.watchLastMessage('peer@example.org').first)
                ?.kind,
            PreviewKind.decryptionFailed,
          );
        },
      );
    }

    for (final (track, expected) in [
      (Track.pqOmemo, EncModeToken.pqOmemo),
      (Track.omemo, EncModeToken.omemo),
      (null, EncModeToken.none),
    ]) {
      test(
        'inbound ${track?.name ?? "undeclared"} is stored as ${expected.wire}',
        () async {
          await service.storeInbound(message(body: 'hi', track: track));
          final row =
              (await db.messagesDao.watchMessages('peer@example.org').first)
                  .single;
          expect(row.encMode, expected.wire);
        },
      );
    }

    test('messages without ids cannot be deduplicated', () async {
      await service.storeInbound(message(body: 'x', stanzaId: null));
      await service.storeInbound(message(body: 'x', stanzaId: null));
      // Without an id we cannot deduplicate, so the second copy is kept —
      // but the first must not be lost, which is the part that matters.
      final rows = await db.messagesDao.watchMessages('peer@example.org').first;
      expect(rows.map((m) => m.body), ['x', 'x']);
    });

    test('the archived timestamp is preserved when present', () async {
      final when = DateTime(2026, 3, 4, 5, 6, 7);
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('peer@example.org/phone'),
          body: 'old',
          stanzaId: 's3',
          archivePurpose: ArchivePurpose.history,
          archiveTimestamp: when,
        ),
      );
      final rows = await db.messagesDao.watchMessages('peer@example.org').first;
      expect(rows.single.timestamp, when);
    });

    const both = [
      InboundTranslation(lang: 'fr', text: 'bonjour', sourceLang: 'en'),
      InboundTranslation(lang: 'de', text: 'hallo', sourceLang: 'en'),
    ];

    const peer = 'peer@example.org';
    const other = 'other@example.org';
    InboundMessage event(
      String chat, {
      String? corrects,
      String? retracts,
      String? roomId,
      String? originId,
    }) => InboundMessage(
      from: JID.fromString('$chat/phone'),
      body: corrects == null ? 'before' : 'after',
      stanzaId: 'shared',
      originId: originId,
      corrects: corrects,
      retracts: retracts,
      roomStanzaId: roomId,
      type: roomId == null ? 'chat' : 'groupchat',
      translations: both,
    );

    test(
      'edits and retractions from another own device update the original',
      () async {
        const own = 'me@example.org';
        await service.insertMessage(
          MessagesCompanion.insert(
            chatJid: peer,
            sender: 'me',
            incoming: false,
            stanzaId: const Value('mine'),
            body: 'draft',
          ),
        );
        for (final edit in [true, false]) {
          final result = await service.storeInbound(
            InboundMessage(
              from: JID.fromString('$own/desktop'),
              to: JID.fromString(peer),
              carbonDirection: CarbonDirection.sent,
              body: edit ? 'edited' : '',
              stanzaId: 'action',
              corrects: edit ? 'mine' : null,
              retracts: edit ? null : 'mine',
            ),
            ownBare: own,
          );
          expect(result, InboundResult.silent);
          final row = (await db.messagesDao.watchMessages(peer).first).single;
          expect(row.body, 'edited');
          expect(row.retracted, !edit);
        }
      },
    );

    test('direct peers cannot change our outgoing messages', () async {
      await service.insertMessage(
        MessagesCompanion.insert(
          chatJid: peer,
          sender: 'me',
          incoming: false,
          stanzaId: const Value('shared'),
          body: 'mine',
        ),
      );
      await service.storeInbound(event(peer, corrects: 'shared'));
      await service.storeInbound(event(peer, retracts: 'shared'));
      final row = (await db.messagesDao.watchMessages(peer).first).single;
      expect(row.body, 'mine');
      expect(row.retracted, isFalse);
    });

    test('room edits and retractions require the original occupant', () async {
      await service.storeInbound(event(peer, roomId: 'server'));
      for (final edit in [true, false]) {
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/elsewhere'),
            type: 'groupchat',
            body: 'other',
            stanzaId: 'action',
            corrects: edit ? 'shared' : null,
            retracts: edit ? null : 'server',
          ),
        );
      }
      final row = (await db.messagesDao.watchMessages(peer).first).single;
      expect(row.body, 'before');
      expect(row.retracted, isFalse);
      await service.storeInbound(
        event(peer, corrects: 'shared', roomId: 'updated'),
      );
      expect(
        (await db.messagesDao.watchMessages(peer).first).single.body,
        'after',
      );
      await service.storeInbound(event(peer));
      expect(
        await db.translationsDao.watchMessageTranslations(peer).first,
        isEmpty,
      );
    });

    test('pending room edits are scoped to their author', () async {
      await service.storeInbound(
        event(peer, corrects: 'shared', roomId: 'update'),
      );
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('$peer/someone'),
          type: 'groupchat',
          body: 'original',
          stanzaId: 'shared',
        ),
      );
      expect(
        (await db.messagesDao.watchMessages(peer).first).single.body,
        'original',
      );
    });

    test('direct edits can switch devices but cannot downgrade an encrypted message', () async {
      await service.storeInbound(message(body: 'original', track: Track.omemo));
      for (final track in [Track.none, Track.omemo]) {
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/tablet'),
            body: 'edited',
            stanzaId: 'edit',
            corrects: 's1',
            track: track,
          ),
        );
        final row = (await db.messagesDao.watchMessages(peer).first).single;
        expect(row.body, track == Track.none ? 'original' : 'edited');
        expect(EncModeToken.parse(row.encMode).track, Track.omemo);
      }
    });

    test('replayed edits do not overwrite newer text', () async {
      await service.storeInbound(event(peer));
      for (final day in [2, 1]) {
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/tablet'),
            body: 'edit $day',
            stanzaId: 'edit-$day',
            corrects: 'shared',
            archivePurpose: ArchivePurpose.history,
            archiveTimestamp: DateTime.utc(2026, 1, day),
          ),
        );
      }
      expect(
        (await db.messagesDao.watchMessages(peer).first).single.body,
        'edit 2',
      );
    });

    test(
      'an edit invalidates translations only in the target conversation',
      () async {
        await service.storeInbound(event(peer));
        await service.storeInbound(event(other));
        expect(
          await service.storeInbound(event(peer, corrects: 'shared')),
          InboundResult.silent,
        );
        expect(
          (await db.messagesDao.watchMessages(peer).first).single.body,
          'after',
        );
        expect(
          (await db.messagesDao.watchMessages(other).first).single.body,
          'before',
        );
        expect(
          await db.translationsDao.watchMessageTranslations(peer).first,
          isEmpty,
        );
        expect(
          await db.translationsDao.watchMessageTranslations(other).first,
          hasLength(2),
        );
      },
    );

    test('only the intended chat can consume a pending edit', () async {
      expect(
        await service.storeInbound(event(peer, corrects: 'shared')),
        InboundResult.silent,
      );
      await service.storeInbound(event(other));
      await service.storeInbound(event(peer));
      expect(
        (await db.messagesDao.watchMessages(other).first).single.body,
        'before',
      );
      expect(
        (await db.messagesDao.watchMessages(peer).first).single.body,
        'after',
      );
      await service.storeInbound(event(peer));
      expect(
        await db.translationsDao.watchMessageTranslations(peer).first,
        isEmpty,
      );
    });

    test(
      'room ids are scoped to the room even for moderation metadata',
      () async {
        for (final chat in [peer, other]) {
          await service.storeInbound(event(chat, roomId: 'room-id'));
        }
        await service.storeInbound(
          event(peer, retracts: 'room-id', roomId: 'new'),
        );
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString(peer),
            type: 'groupchat',
            body: '',
            stanzaId: 'mod',
            retracts: 'room-id',
            moderatedBy: 'moderator',
            moderationReason: 'spam',
          ),
        );
        final first = (await db.messagesDao.watchMessages(peer).first).single;
        expect(first.retracted, isTrue);
        expect(first.retractedBy, 'moderator');
        expect(first.retractedReason, 'spam');
        final second = (await db.messagesDao.watchMessages(other).first).single;
        expect(second.retracted, isFalse);
        expect(second.retractedBy, isEmpty);
        expect(second.retractedReason, isEmpty);
        expect(
          await db.translationsDao.watchMessageTranslations(other).first,
          hasLength(2),
        );
      },
    );

    test(
      'direct retractions cannot reach a matching id in another chat',
      () async {
        await service.storeInbound(event(peer));
        await service.storeInbound(event(other));
        expect(
          await service.storeInbound(event(peer, retracts: 'shared')),
          InboundResult.silent,
        );
        expect(
          (await db.messagesDao.watchMessages(peer).first).single.retracted,
          isTrue,
        );
        expect(
          (await db.messagesDao.watchMessages(other).first).single.retracted,
          isFalse,
        );
      },
    );

    test(
      'peer retraction cannot delete an encrypted original without evidence',
      () async {
        const own = 'me@example.org';
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/phone'),
            type: 'chat',
            body: 'secret',
            stanzaId: 'protected',
            track: Track.omemo,
          ),
        );
        expect(
          EncModeToken.parse(
            (await db.messagesDao.messageWithStanzaId(
              peer,
              'protected',
            ))!.encMode,
          ).track,
          Track.omemo,
        );
        await service.storeInbound(event(peer, retracts: 'protected'));
        // MAM and Carbon only prove forwarding, not that the peer's retraction
        // is bound to the device that wrote the original.
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/phone'),
            to: JID.fromString(own),
            type: 'chat',
            body: '',
            stanzaId: 'retract-mam',
            retracts: 'protected',
            archivePurpose: ArchivePurpose.history,
          ),
          ownBare: own,
        );
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/phone'),
            to: JID.fromString(own),
            type: 'chat',
            body: '',
            stanzaId: 'retract-carbon',
            retracts: 'protected',
            carbonDirection: CarbonDirection.received,
          ),
          ownBare: own,
        );
        // Even an SCE-open retraction from a peer is refused while the device
        // fingerprint needed to bind it to the original is not stored.
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/phone'),
            type: 'chat',
            body: '',
            stanzaId: 'retract-sce',
            retracts: 'protected',
            track: Track.pqOmemo,
            decrypted: true,
            authenticated: true,
          ),
        );
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/phone'),
            type: 'chat',
            body: '',
            stanzaId: 'tomb',
            retracts: 'protected',
            retractionTombstone: true,
          ),
        );
        expect(
          (await db.messagesDao.messageWithStanzaId(
            peer,
            'protected',
          ))!.retracted,
          isFalse,
        );
        // Local operations keep working without network authorization.
        expect(await service.markRetracted(peer, 'protected'), isTrue);
        expect(
          (await db.messagesDao.messageWithStanzaId(
            peer,
            'protected',
          ))!.retracted,
          isTrue,
        );
      },
    );

    test(
      'own-account wrappers and nicknames cannot retract protected messages',
      () async {
        const own = 'me@example.org';
        for (final (id, archive, carbon) in [
          (
            'own-protected-mam',
            ArchivePurpose.accountCatchUp,
            null as CarbonDirection?,
          ),
          ('own-protected-carbon', null, CarbonDirection.sent),
        ]) {
          await service.insertMessage(
            MessagesCompanion.insert(
              chatJid: peer,
              sender: 'me',
              incoming: false,
              body: 'secret',
              stanzaId: Value(id),
              encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
            ),
          );
          await service.storeInbound(
            InboundMessage(
              from: JID.fromString('$own/pc'),
              to: JID.fromString(peer),
              type: 'chat',
              body: '',
              stanzaId: 'retract-$id',
              retracts: id,
              archivePurpose: archive,
              carbonDirection: carbon,
            ),
            ownBare: own,
          );
          expect(
            (await db.messagesDao.messageWithStanzaId(peer, id))!.retracted,
            isFalse,
            reason: '$id still needs a stored device fingerprint',
          );
        }
        // The current room nickname alone is not proof of an old own event.
        const room = 'own-nick-room@example.org';
        await db.conversationsDao.upsertChat(
          room,
          isGroup: true,
          mucNick: 'me',
          mucPrivateNonAnonymous: true,
        );
        await service.insertMessage(
          MessagesCompanion.insert(
            chatJid: room,
            sender: 'me',
            incoming: false,
            body: 'room secret',
            stanzaId: const Value('own-room-protected'),
            roomStanzaId: const Value('server-own'),
            encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
          ),
        );
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$room/me'),
            type: 'groupchat',
            body: '',
            stanzaId: 'own-room-retract',
            retracts: 'server-own',
            archivePurpose: ArchivePurpose.roomCatchUp,
          ),
          ownBare: own,
        );
        expect(
          (await db.messagesDao.messageWithStanzaId(
            room,
            'own-room-protected',
          ))!.retracted,
          isFalse,
        );
      },
    );

    test(
      'protected room retractions need authenticated XEP-0425 moderation',
      () async {
        const room = 'moderation-room@example.org';
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$room/Alice'),
            type: 'groupchat',
            body: 'spam',
            stanzaId: 'room-orig',
            roomStanzaId: 'server-1',
            track: Track.pqOmemo,
          ),
        );
        final original = (await db.messagesDao.messageWithStanzaId(
          room,
          'room-orig',
        ))!;
        expect(EncModeToken.parse(original.encMode).track, Track.pqOmemo);
        // A plain room retraction without the moderation element is refused.
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString(room),
            type: 'groupchat',
            body: '',
            stanzaId: 'plain-retract',
            retracts: 'server-1',
          ),
        );
        expect(
          (await db.messagesDao.messageWithStanzaId(
            room,
            'room-orig',
          ))!.retracted,
          isFalse,
        );
        // The room-authenticated moderation still applies.
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString(room),
            type: 'groupchat',
            body: '',
            stanzaId: 'mod-retract',
            retracts: 'server-1',
            archivePurpose: ArchivePurpose.roomCatchUp,
            moderated: true,
            moderatedBy: 'mod',
            moderationReason: 'spam',
          ),
        );
        final retracted = (await db.messagesDao.messageWithStanzaId(
          room,
          'room-orig',
        ))!;
        expect(retracted.retracted, isTrue);
        expect(retracted.retractedBy, 'mod');
        expect(retracted.retractedReason, 'spam');
      },
    );

    test(
      'an empty origin id still allows deduplication by stanza id',
      () async {
        await service.storeInbound(event(peer, originId: ''));
        await service.storeInbound(event(peer, originId: ''));
        expect(
          (await db.messagesDao.watchMessages(peer).first).single.stanzaId,
          'shared',
        );
      },
    );

    test(
      'unauthenticated reactions cannot attach to a PQ-protected message',
      () async {
        const own = 'me@example.org';
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$peer/phone'),
            type: 'chat',
            body: 'secret',
            stanzaId: 'protected-target',
            track: Track.pqOmemo,
          ),
          ownBare: own,
        );
        Future<void> react({
          required String id,
          String from = '$peer/phone',
          String? to,
          String reactor = peer,
          ArchivePurpose? archive,
          CarbonDirection? carbon,
          Track? track,
          bool decrypted = false,
          bool authenticated = false,
        }) => service.storeInbound(
          InboundMessage(
            from: JID.fromString(from),
            to: JID.fromString(to ?? '$own/phone'),
            type: 'chat',
            body: '',
            stanzaId: id,
            track: track,
            decrypted: decrypted,
            authenticated: authenticated,
            archivePurpose: archive,
            carbonDirection: carbon,
            reactions: ReactionUpdate(
              targetId: 'protected-target',
              reactor: reactor,
              emojis: const ['👍'],
            ),
          ),
          ownBare: own,
        );
        Future<List<String>> emojis() async => [
          for (final r in await db.messagesDao.allReactions(
            peer,
            'protected-target',
          ))
            r.emoji,
        ];

        // Bare, MAM-forwarded and Carbon-forwarded peer reactions are all
        // unauthenticated control events.
        await react(id: 'react-bare');
        expect(await emojis(), isEmpty);
        await react(id: 'react-mam', archive: ArchivePurpose.history);
        expect(await emojis(), isEmpty);
        await react(id: 'react-carbon', carbon: CarbonDirection.received);
        expect(await emojis(), isEmpty);
        // Opening a legacy OMEMO body does not authenticate an outer metadata
        // element.
        await react(
          id: 'react-legacy',
          archive: ArchivePurpose.history,
          track: Track.omemo,
          decrypted: true,
        );
        expect(await emojis(), isEmpty);
        // An SCE-open reaction is accepted even when MAM forwards it.
        await react(
          id: 'react-sce',
          archive: ArchivePurpose.history,
          track: Track.pqOmemo,
          decrypted: true,
          authenticated: true,
        );
        expect(await emojis(), ['👍']);
        // Own-account state sync is accepted without the peer SCE envelope.
        await react(
          id: 'react-own',
          from: '$own/pc',
          to: peer,
          reactor: own,
          carbon: CarbonDirection.sent,
        );
        expect(await emojis(), contains('👍'));
        expect(
          (await db.messagesDao.allReactions(
            peer,
            'protected-target',
          )).where((r) => r.reactor == own).map((r) => r.emoji),
          ['👍'],
        );
      },
    );

    test('unauthenticated reactions still work on plaintext rows', () async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('$peer/phone'),
          type: 'chat',
          body: 'plain',
          stanzaId: 'plain-target',
        ),
      );
      // A PQ chat preference alone does not turn a plaintext row into
      // protection evidence.
      await db.conversationsDao.setTrackOverride(peer, Track.pqOmemo);
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('$peer/phone'),
          type: 'chat',
          body: '',
          stanzaId: 'react-plain',
          reactions: const ReactionUpdate(
            targetId: 'plain-target',
            reactor: peer,
            emojis: ['😂'],
          ),
        ),
      );
      expect(
        (await db.messagesDao.allReactions(
          peer,
          'plain-target',
        )).map((r) => r.emoji),
        ['😂'],
      );
      // MAM and Carbon forwarding remain accepted when the target itself is
      // known plaintext.
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('$peer/phone'),
          to: JID.fromString('me@example.org/phone'),
          type: 'chat',
          body: '',
          stanzaId: 'react-plain-mam',
          archivePurpose: ArchivePurpose.history,
          reactions: const ReactionUpdate(
            targetId: 'plain-target',
            reactor: peer,
            emojis: ['😀'],
          ),
        ),
        ownBare: 'me@example.org',
      );
      expect(
        (await db.messagesDao.allReactions(
          peer,
          'plain-target',
        )).map((r) => r.emoji),
        ['😀'],
      );
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('$peer/phone'),
          to: JID.fromString('me@example.org/phone'),
          type: 'chat',
          body: '',
          stanzaId: 'react-plain-carbon',
          carbonDirection: CarbonDirection.received,
          reactions: const ReactionUpdate(
            targetId: 'plain-target',
            reactor: peer,
            emojis: ['🤔'],
          ),
        ),
        ownBare: 'me@example.org',
      );
      expect(
        (await db.messagesDao.allReactions(
          peer,
          'plain-target',
        )).map((r) => r.emoji),
        ['🤔'],
      );
    });

    test(
      'a current room nickname does not make a reaction own-account state',
      () async {
        const room = 'reaction-room@example.org';
        const own = 'me@example.org';
        await db.conversationsDao.upsertChat(
          room,
          isGroup: true,
          mucNick: 'me',
          mucPrivateNonAnonymous: true,
        );
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$room/Alice'),
            type: 'groupchat',
            body: 'secret',
            stanzaId: 'room-target',
            roomStanzaId: 'server-room-target',
            track: Track.pqOmemo,
          ),
          ownBare: own,
        );
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('$room/me'),
            type: 'groupchat',
            body: '',
            stanzaId: 'react-own-nick',
            archivePurpose: ArchivePurpose.history,
            reactions: const ReactionUpdate(
              targetId: 'server-room-target',
              reactor: 'me',
              emojis: ['👍'],
            ),
          ),
          ownBare: own,
        );
        expect(
          await db.messagesDao.allReactions(room, 'server-room-target'),
          isEmpty,
        );
      },
    );

    test(
      'an address used as a stanza id cannot suppress later messages',
      () async {
        await service.storeInbound(
          message(body: 'first', stanzaId: '$peer/phone'),
        );
        await service.storeInbound(message(body: 'second', stanzaId: 'later'));
        expect(await db.messagesDao.watchMessages(peer).first, hasLength(2));
      },
    );

    test('concurrent delivery of the same message stores one row', () async {
      final results = await Future.wait([
        for (var i = 0; i < 3; i++) service.storeInbound(event(peer)),
      ]);
      expect(
        results,
        unorderedEquals([
          InboundResult.incoming,
          InboundResult.silent,
          InboundResult.silent,
        ]),
      );
      expect(await db.messagesDao.watchMessages(peer).first, hasLength(1));
    });

    test('older archive pages cannot replace or restore reactions', () async {
      Future<InboundResult> replay(int day, List<String> emojis) =>
          service.storeInbound(
            InboundMessage(
              stanzaId: 'reaction-$day',
              from: JID.fromString(peer),
              body: '',
              archivePurpose: ArchivePurpose.history,
              archiveTimestamp: DateTime.utc(2024, 1, day),
              reactions: ReactionUpdate(
                targetId: 'shared',
                reactor: peer,
                emojis: emojis,
              ),
            ),
          );
      await replay(2, ['👍']);
      await replay(1, ['😂']);
      expect(
        (await db.messagesDao.allReactions(peer, 'shared')).single.emoji,
        '👍',
      );
      await replay(3, []);
      await replay(2, ['👍']);
      expect(
        await db.messagesDao.reactionGroups(peer, 'shared', myJid: 'me'),
        isEmpty,
      );
      await replay(4, ['😂']);
      expect(
        (await db.messagesDao.allReactions(peer, 'shared')).single.emoji,
        '😂',
      );
    });

    test('a reaction is metadata and cannot create an empty message', () async {
      final result = await service.storeInbound(
        InboundMessage(
          from: JID.fromString(peer),
          body: '',
          stanzaId: 'event',
          reactions: const ReactionUpdate(
            targetId: 'shared',
            reactor: peer,
            emojis: ['👍'],
          ),
        ),
      );
      expect(await db.messagesDao.watchMessages(peer).first, isEmpty);
      expect(result, InboundResult.silent);
      expect(
        (await db.messagesDao.allReactions(peer, 'shared')).single.emoji,
        '👍',
      );
    });

    test('an incoming message stores every translation', () async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('peer@example.org/phone'),
          body: 'hello',
          stanzaId: 'tr1',
          translations: both,
        ),
      );
      final rows = await db.translationsDao
          .watchMessageTranslations('peer@example.org')
          .first;
      expect(rows.map((r) => r.lang).toSet(), {'fr', 'de'});
      expect(rows.map((r) => r.body).toSet(), {'bonjour', 'hallo'});
    });

    test('a copy we already have still keeps the translations', () async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('peer@example.org/phone'),
          body: 'hello',
          stanzaId: 'tr2',
        ),
      );
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('peer@example.org/phone'),
          body: 'hello',
          stanzaId: 'tr2',
          translations: both,
        ),
      );
      final messages = await db.messagesDao
          .watchMessages('peer@example.org')
          .first;
      expect(messages, hasLength(1));
      final rows = await db.translationsDao
          .watchMessageTranslations('peer@example.org')
          .first;
      expect(rows.map((r) => r.lang).toSet(), {'fr', 'de'});
    });

    test('our own archived message stores its translations too', () async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('me@example.org/phone'),
          to: JID.fromString('peer@example.org'),
          body: 'hello',
          stanzaId: 'tr3',
          archivePurpose: ArchivePurpose.history,
          translations: both,
        ),
        ownBare: 'me@example.org',
      );
      final rows = await db.translationsDao
          .watchMessageTranslations('peer@example.org')
          .first;
      expect(rows.map((r) => r.lang).toSet(), {'fr', 'de'});
    });

    test(
      'a carbon fills translations without storing another bubble',
      () async {
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('me@example.org/phone'),
            to: JID.fromString('peer@example.org'),
            body: 'hello',
            stanzaId: 'tr4',
            archivePurpose: ArchivePurpose.history,
          ),
          ownBare: 'me@example.org',
        );
        await db.translationsDao.replaceMessageTranslations(
          chatJid: 'peer@example.org',
          stanzaId: 'tr4',
          rows: [
            (
              lang: kLocalOriginalLang,
              body: 'typed',
              sourceLang: '',
              engine: '',
            ),
          ],
        );
        await service.storeInbound(
          InboundMessage(
            from: JID.fromString('me@example.org/phone'),
            to: JID.fromString('peer@example.org'),
            body: 'hello',
            stanzaId: 'tr4',
            carbonDirection: CarbonDirection.sent,
            translations: both,
          ),
          ownBare: 'me@example.org',
        );
        expect(await db.conversationsDao.getChat('me@example.org'), isNull);
        final messages = await db.messagesDao
            .watchMessages('peer@example.org')
            .first;
        expect(messages, hasLength(1));
        final rows = await db.translationsDao
            .watchMessageTranslations('peer@example.org')
            .first;
        expect(rows.map((r) => r.lang).toSet(), {
          kLocalOriginalLang,
          'fr',
          'de',
        });
      },
    );

    test('a room reflection of our message keeps the translations', () async {
      const room = 'room@conference.example.org';
      await db.conversationsDao.upsertChat(room, isGroup: true, mucNick: 'me');
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('$room/me'),
          body: 'hello',
          stanzaId: 'tr5',
          type: 'groupchat',
        ),
      );
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('$room/me'),
          body: 'hello',
          stanzaId: 'tr5',
          type: 'groupchat',
          translations: both,
        ),
      );
      final messages = await db.messagesDao.watchMessages(room).first;
      expect(messages, hasLength(1));
      expect(messages.single.incoming, isFalse);
      final rows = await db.translationsDao
          .watchMessageTranslations(room)
          .first;
      expect(rows.map((r) => r.lang).toSet(), {'fr', 'de'});
    });
  });
}
