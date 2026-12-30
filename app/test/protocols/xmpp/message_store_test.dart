// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/chat/forwarding.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart'
    show PqDecryptFailure;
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
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      const chat = 'peer@example.org';
      await db.upsertChat(chat);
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
                await db.messageWithStanzaId(chat, 'confirmed'),
                isNotNull,
              );
              return null;
            },
      );
      expect(outcome.ok, isFalse);
      expect(calls, 2);
      final row = await db.messageWithStanzaId(chat, 'confirmed');
      expect(row?.body, 'comment');
      expect(row?.forwardBody, 'first');
      expect(row?.forwardAuthor, 'a@test');
      expect(row?.encMode, Track.none.stored);
    },
  );

  group('inbound storage is idempotent', () {
    late AppDatabase db;
    late XmppMessageStore service;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      service = XmppMessageStore(db);
    });
    tearDown(() => db.close());

    InboundMessage message({
      required String body,
      String? stanzaId = 's1',
      bool carbon = false,
      String from = 'peer@example.org/phone',
      Track? track,
    }) => InboundMessage(
      from: JID.fromString(from),
      body: body,
      stanzaId: stanzaId,
      isCarbonCopy: carbon,
      track: track,
    );

    test('a late download cannot restore cleared chat history', () async {
      const chat = 'peer@example.org';
      await db.upsertChat(chat);
      final id = await db.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: chat,
          sender: chat,
          body: 'file',
          incoming: true,
        ),
      );
      await db.clearChatMessages(chat);
      expect(await service.attachDownload(id, 'missing'), isNull);
      expect(await db.messageById(id), isNull);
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
        final rows = await db.watchMessages(room.toString()).first;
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
        final row = (await db.watchMessages('peer@example.org').first).single;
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

      final rows = await db.watchMessages('peer@example.org').first;
      expect(rows.length, 1);
      expect(rows.single.body, 'hello');
      expect(rows.single.incoming, isTrue);
    });

    test('a carbon is not stored at all', () async {
      await service.storeInbound(
        message(body: 'mine', stanzaId: 'c1', carbon: true),
      );
      final rows = await db.watchMessages('peer@example.org').first;
      expect(rows, isEmpty);
      // The chat itself is still created, so the conversation appears.
      final chats = await db.watchChats().first;
      expect(chats.map((c) => c.jid), contains('peer@example.org'));
    });

    test('own archived outbound lands in the peer chat as outgoing', () async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('me@example.org/phone'),
          to: JID.fromString('peer@example.org'),
          body: 'sent while offline',
          stanzaId: 'out1',
          fromArchive: true,
          archiveTimestamp: DateTime.utc(2024, 1, 2),
        ),
        ownBare: 'me@example.org',
      );
      final rows = await db.watchMessages('peer@example.org').first;
      expect(rows.length, 1);
      expect(rows.single.body, 'sent while offline');
      expect(rows.single.incoming, isFalse);
      final self = await db.watchMessages('me@example.org').first;
      expect(self, isEmpty);
    });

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
        final rows = await db.watchMessages('peer@example.org').first;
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
        final row = (await db.watchMessages('peer@example.org').first).single;
        expect(row.body, isEmpty);
        expect(row.encMode, 'error');
      },
    );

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
          final row = (await db.watchMessages('peer@example.org').first).single;
          final token = EncModeToken.parse(row.encMode);
          expect(token.track, isNull);
          expect(token.security.decryptionFailed, isTrue);
          expect(token.security.scheme, track.scheme);
          expect(token.security.trust, isNull);
          expect(
            (await db.watchLastMessage('peer@example.org').first)?.kind,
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
          final row = (await db.watchMessages('peer@example.org').first).single;
          expect(row.encMode, expected.wire);
        },
      );
    }

    test('messages without ids cannot be deduplicated', () async {
      await service.storeInbound(message(body: 'x', stanzaId: null));
      await service.storeInbound(message(body: 'x', stanzaId: null));
      // Without an id we cannot deduplicate, so the second copy is kept —
      // but the first must not be lost, which is the part that matters.
      final rows = await db.watchMessages('peer@example.org').first;
      expect(rows.map((m) => m.body), ['x', 'x']);
    });

    test('the archived timestamp is preserved when present', () async {
      final when = DateTime(2026, 3, 4, 5, 6, 7);
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('peer@example.org/phone'),
          body: 'old',
          stanzaId: 's3',
          fromArchive: true,
          archiveTimestamp: when,
        ),
      );
      final rows = await db.watchMessages('peer@example.org').first;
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
              isCarbonCopy: true,
              body: edit ? 'edited' : '',
              stanzaId: 'action',
              corrects: edit ? 'mine' : null,
              retracts: edit ? null : 'mine',
            ),
            ownBare: own,
          );
          expect(result, InboundResult.silent);
          final row = (await db.watchMessages(peer).first).single;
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
      final row = (await db.watchMessages(peer).first).single;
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
      final row = (await db.watchMessages(peer).first).single;
      expect(row.body, 'before');
      expect(row.retracted, isFalse);
      await service.storeInbound(
        event(peer, corrects: 'shared', roomId: 'updated'),
      );
      expect((await db.watchMessages(peer).first).single.body, 'after');
      await service.storeInbound(event(peer));
      expect(await db.watchMessageTranslations(peer).first, isEmpty);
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
      expect((await db.watchMessages(peer).first).single.body, 'original');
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
        final row = (await db.watchMessages(peer).first).single;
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
            fromArchive: true,
            archiveTimestamp: DateTime.utc(2026, 1, day),
          ),
        );
      }
      expect((await db.watchMessages(peer).first).single.body, 'edit 2');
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
        expect((await db.watchMessages(peer).first).single.body, 'after');
        expect((await db.watchMessages(other).first).single.body, 'before');
        expect(await db.watchMessageTranslations(peer).first, isEmpty);
        expect(await db.watchMessageTranslations(other).first, hasLength(2));
      },
    );

    test('only the intended chat can consume a pending edit', () async {
      expect(
        await service.storeInbound(event(peer, corrects: 'shared')),
        InboundResult.silent,
      );
      await service.storeInbound(event(other));
      await service.storeInbound(event(peer));
      expect((await db.watchMessages(other).first).single.body, 'before');
      expect((await db.watchMessages(peer).first).single.body, 'after');
      await service.storeInbound(event(peer));
      expect(await db.watchMessageTranslations(peer).first, isEmpty);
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
        final first = (await db.watchMessages(peer).first).single;
        expect(first.retracted, isTrue);
        expect(first.retractedBy, 'moderator');
        expect(first.retractedReason, 'spam');
        final second = (await db.watchMessages(other).first).single;
        expect(second.retracted, isFalse);
        expect(second.retractedBy, isEmpty);
        expect(second.retractedReason, isEmpty);
        expect(await db.watchMessageTranslations(other).first, hasLength(2));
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
        expect((await db.watchMessages(peer).first).single.retracted, isTrue);
        expect((await db.watchMessages(other).first).single.retracted, isFalse);
      },
    );

    test(
      'an empty origin id still allows deduplication by stanza id',
      () async {
        await service.storeInbound(event(peer, originId: ''));
        await service.storeInbound(event(peer, originId: ''));
        expect((await db.watchMessages(peer).first).single.stanzaId, 'shared');
      },
    );

    test(
      'an address used as a stanza id cannot suppress later messages',
      () async {
        await service.storeInbound(
          message(body: 'first', stanzaId: '$peer/phone'),
        );
        await service.storeInbound(message(body: 'second', stanzaId: 'later'));
        expect(await db.watchMessages(peer).first, hasLength(2));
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
      expect(await db.watchMessages(peer).first, hasLength(1));
    });

    test('older archive pages cannot replace or restore reactions', () async {
      Future<InboundResult> replay(int day, List<String> emojis) =>
          service.storeInbound(
            InboundMessage(
              stanzaId: 'reaction-$day',
              from: JID.fromString(peer),
              body: '',
              fromArchive: true,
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
      expect((await db.allReactions(peer, 'shared')).single.emoji, '👍');
      await replay(3, []);
      await replay(2, ['👍']);
      expect(await db.reactionGroups(peer, 'shared', myJid: 'me'), isEmpty);
      await replay(4, ['😂']);
      expect((await db.allReactions(peer, 'shared')).single.emoji, '😂');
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
      expect(await db.watchMessages(peer).first, isEmpty);
      expect(result, InboundResult.silent);
      expect((await db.allReactions(peer, 'shared')).single.emoji, '👍');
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
      final rows = await db.watchMessageTranslations('peer@example.org').first;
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
      final messages = await db.watchMessages('peer@example.org').first;
      expect(messages, hasLength(1));
      final rows = await db.watchMessageTranslations('peer@example.org').first;
      expect(rows.map((r) => r.lang).toSet(), {'fr', 'de'});
    });

    test('our own archived message stores its translations too', () async {
      await service.storeInbound(
        InboundMessage(
          from: JID.fromString('me@example.org/phone'),
          to: JID.fromString('peer@example.org'),
          body: 'hello',
          stanzaId: 'tr3',
          fromArchive: true,
          translations: both,
        ),
        ownBare: 'me@example.org',
      );
      final rows = await db.watchMessageTranslations('peer@example.org').first;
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
            fromArchive: true,
          ),
          ownBare: 'me@example.org',
        );
        await db.replaceMessageTranslations(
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
            isCarbonCopy: true,
            translations: both,
          ),
          ownBare: 'me@example.org',
        );
        expect(await db.getChat('me@example.org'), isNull);
        final messages = await db.watchMessages('peer@example.org').first;
        expect(messages, hasLength(1));
        final rows = await db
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
      await db.upsertChat(room, isGroup: true, mucNick: 'me');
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
      final messages = await db.watchMessages(room).first;
      expect(messages, hasLength(1));
      expect(messages.single.incoming, isFalse);
      final rows = await db.watchMessageTranslations(room).first;
      expect(rows.map((r) => r.lang).toSet(), {'fr', 'de'});
    });
  });
}
