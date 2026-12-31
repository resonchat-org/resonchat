// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/connection/message_confirmation.dart';
import 'package:resonchat/protocols/xmpp/delivery.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_mapper.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/media/http_files.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/protocols/xmpp/timeline.dart';

const room = 'room@conference.example.org';
const me = 'me@example.org';
const alice = (room: room, nick: 'Alice', identity: 'jid:a@example.org');
const quote = (id: 'original', author: 'Alice', body: 'private');
final l = lookupAppLocalizations(const Locale('en'));
final confirm = ChatTrackConfirm(
  confirmPlaintext: ({required contact, required alternative}) async =>
      fail('unexpected downgrade'),
);

class _Wire extends Fake implements XmppConnection {
  final sent = <Stanza>[];
  final tracker = MessageConfirmation(() => false);
  @override
  T? getManagerById<T extends XmppManagerBase>(String id) =>
      id == MessageConfirmation.managerId ? tracker as T : null;
  @override
  Future<XMLNode?> sendStanza(StanzaDetails details) async {
    final stanza = details.stanza;
    sent.add(stanza);
    await tracker.getOutgoingPostStanzaHandlers().single.callback(
      stanza,
      StanzaHandlerData(false, false, stanza, TypedMap()),
    );
    return null;
  }
}

class _Files extends Fake implements HttpFileService {
  void Function()? onUpload;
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
    onUpload?.call();
    return UploadedFile(
      shareUrl: 'https://files.example.org/file',
      mime: 'text/plain',
      fileName: fileName,
      size: clear.length,
      encrypted: encrypt,
    );
  }
}

class _Service extends XmppService {
  @override
  final _Wire connection = _Wire();
  final _files = _Files();
  @override
  _Files get httpFiles => _files;
  @override
  String get myJid => me;
  @override
  ConnectionStatus get state => ConnectionStatus.connected;
  final live = RoomState(
    roomJid: JID.fromString(room),
    joined: true,
    nick: 'me',
  );
  void occupy([String? jid = 'a@example.org', String? occupantId]) {
    live.members['Alice'] = RoomMember(
      'Alice',
      Affiliation.member,
      Role.participant,
      realJid: jid == null ? null : JID.fromString(jid),
      occupantId: occupantId,
    );
  }

  @override
  Future<RoomState?> groupChatState(String roomJid) async =>
      roomJid == room ? live : null;
}

class _Session extends Fake implements XmppSession {
  _Session(this.db);
  @override
  final account = StoredAccount(
    id: 'a',
    config: const XmppConfig(me, '', null),
  );
  @override
  OutgoingTransport transport(String id, XmppSendOptions options) =>
      XmppMessaging(this, id, options);
  @override
  final AccountDatabase db;
  @override
  final _Service xmpp = _Service()..occupy();
  @override
  late final messages = XmppMessageStore(db);
  @override
  bool outboxReady = false;
  @override
  ConnectionStatus get status => ConnectionStatus.connected;
  @override
  MessagingService messaging(String id, {SendOptions? options}) =>
      XmppMessaging(this, id, options as XmppSendOptions);
  XmppMessaging service({RoomRecipient? selected, Track track = Track.none}) =>
      XmppMessaging(
        this,
        room,
        XmppSendOptions(
          isGroup: true,
          pinnedTrack: track,
          privateRecipient: selected,
          confirm: confirm,
        ),
      );
}

void main() {
  late AccountDatabase db;
  late _Session session;
  late List<Stanza> sent;
  setUp(() async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    db = AccountDatabase(NativeDatabase.memory());
    session = _Session(db);
    sent = session.xmpp.connection.sent;
    await db.conversationsDao.upsertChat(room, isGroup: true, mucNick: 'me');
  });
  tearDown(() => db.close());

  Future<void> receive({
    String type = 'chat',
    String identity = 'jid:a@example.org',
    Track? track,
  }) async {
    await session.messages.storeInbound(
      InboundMessage(
        from: JID.fromString('$room/Alice'),
        body: 'private',
        stanzaId: 'original',
        type: type,
        privateIdentity: identity,
        markable: true,
        track: track,
      ),
    );
  }

  Future<ChatSendResult> reply({
    RoomRecipient? selected,
    Track track = Track.none,
    ChatReplyTarget target = quote,
  }) => session
      .service(selected: selected, track: track)
      .sendText(
        'answer',
        reply: target,
        l10n: l,
        onQueued: () {},
        submittedDraft: 'answer',
      );

  void expectPm(Stanza stanza) {
    expect(stanza.to, '$room/Alice');
    expect(stanza.type, 'chat');
    expect(stanza.firstTag('x', xmlns: mucUserXmlns), isNotNull);
    expect(stanza.firstTag('markable'), isNull);
  }

  test(
    'incoming and own PM quotes bind the same occupant, never the bare room',
    () async {
      await receive();
      final row = (await db.messagesDao.messageWithStanzaId(room, 'original'))!;
      expect(row.markable, isFalse);
      expect(mapXmppMessage(row).privateRecipient, alice);
      expect((await reply()).sent, isTrue);
      final first = sent.single;
      expectPm(first);
      expect(first.firstTag('request', xmlns: 'urn:xmpp:receipts'), isNotNull);
      expect(first.firstTag('reply')?.attributes['id'], 'original');
      final echo = (await db.messagesDao.messageWithStanzaId(room, first.id!))!;
      expect(echo.incoming, isFalse);
      expect(mapXmppMessage(echo).privateRecipient, alice);
      expect(
        (await reply(target: (id: first.id!, author: 'me', body: 'answer')))
            .sent,
        isTrue,
      );
      expectPm(sent.last);
      expect(await session.service().toggleReaction('original', '👋'), isFalse);
      await session.service().markRead(mapXmppMessage(row));
      expect(await session.service().retractMessage('original'), isFalse);
      expect(sent, hasLength(2));
      expect(await session.service().retractMessage(first.id!), isTrue);
      expectPm(sent.last);
      expect(sent.last.toXml(), contains(first.id));
    },
  );

  test(
    'public group traffic stays public even without server stanza IDs',
    () async {
      await receive(type: 'groupchat');
      expect((await reply()).sent, isTrue);
      expect(sent.single.type, 'groupchat');
      expect(sent.single.to, room);
      expect(sent.single.firstTag('x', xmlns: mucUserXmlns), isNull);
    },
  );

  test(
    'a live PM binds at receipt; history never borrows the current owner',
    () async {
      final xmpp = session.xmpp;
      final sender = xmpp.live.members['Alice']!;
      InboundMessage mapped({bool archived = false, String? occupantId}) =>
          inboundFromMessageEvent(
            MessageEvent(
              JID.fromString('$room/Alice'),
              null,
              false,
              TypedMap<StanzaHandlerExtension>.fromList([
                const MessageBodyData('private'),
                MucPrivateMessageData(sender),
                if (archived)
                  MAMData(
                    'query',
                    DelayedDeliveryData(JID.fromString(me), DateTime.utc(2026)),
                  ),
                if (occupantId != null) OccupantIdData(occupantId),
              ]),
              type: 'chat',
              id: 'original',
            ),
            membership: xmpp.membership,
            roomStableIds: const {},
          )!;
      expect(mapped(archived: true).privateIdentity, isEmpty);
      expect(
        mapped(archived: true, occupantId: 'forged').privateIdentity,
        isEmpty,
      );
      final live = mapped();
      expect(live.privateIdentity, alice.identity);
      xmpp.occupy('replacement@example.org');
      await session.messages.storeInbound(live);
      expect((await reply()).failureReason, l.privateRecipientUnavailable);
      expect(sent, isEmpty);
    },
  );

  test('the final wire guard refuses bare, group, mismatched and reused destinations', () async {
    final xmpp = session.xmpp;
    Future<void> reject(JID to, {String type = 'chat'}) async {
      await expectLater(
        xmpp.sendOnTrack(
          to,
          'private',
          track: Track.none,
          privateRecipient: alice,
          messageType: type,
        ),
        throwsA(RoomSendFailure.recipient),
      );
      expect(
        await xmpp.retractMessage(
          to,
          targetId: 'original',
          groupchat: type == 'groupchat',
          privateRecipient: alice,
        ),
        isFalse,
      );
    }

    await reject(JID.fromString(room));
    await reject(alice.address, type: 'groupchat');
    await reject(JID.fromString('$room/Bob'));
    xmpp.occupy('replacement@example.org');
    await reject(alice.address);
    expect(sent, isEmpty);
  });

  test('an edit uses the PM row, never the active public composer or a replacement', () async {
    await receive();
    await reply();
    final id = sent.single.id!;
    final service = session.service();
    expect(await service.submitCorrection(id, 'edited', l10n: l), isNull);
    expectPm(sent.last);
    expect(sent.last.firstTag('replace')?.attributes['id'], id);
    expect(
      (await db.messagesDao.messageWithStanzaId(room, id))?.body,
      'edited',
    );
    session.xmpp.occupy('replacement@example.org');
    expect(
      await service.submitCorrection(id, 'other', l10n: l),
      l.privateRecipientUnavailable,
    );
    expect(await service.retractMessage(id), isFalse);
    expect(sent, hasLength(2));
  });

  test(
    'missing or reused nick, mismatched target and encrypted track keep draft',
    () async {
      await receive();
      await db.draftsDao.setDraft(room, 'answer');
      final other = (room: room, nick: 'Bob', identity: 'jid:b@example.org');
      expect(
        (await reply(selected: other)).failureReason,
        l.privateRecipientUnavailable,
      );
      expect(
        (await reply(track: Track.pqOmemo)).failureReason,
        l.privateMessageEncryptionUnavailable,
      );
      session.xmpp.occupy('b@example.org');
      expect((await reply()).failureReason, l.privateRecipientUnavailable);
      session.xmpp.live.members.clear();
      expect((await reply()).failureReason, l.privateRecipientUnavailable);
      expect(await db.draftsDao.draft(room), 'answer');
      expect(sent, isEmpty);
    },
  );

  test('protected quote is not sent on the plaintext occupant path', () async {
    await receive(track: Track.omemo);
    expect(
      (await reply()).failureReason,
      l.privateMessageEncryptionUnavailable,
    );
    expect(sent, isEmpty);
  });

  test(
    'archive and mirrored outgoing PM know nick, not its current owner',
    () async {
      for (final carbon in [false, true]) {
        final id = 'copy-$carbon';
        await session.messages.storeInbound(
          InboundMessage(
            from: JID.fromString('$me/pc'),
            to: JID.fromString('$room/Alice'),
            type: 'chat',
            stanzaId: id,
            body: 'past',
            privateIdentity: 'id:ours',
            archivePurpose: carbon ? null : ArchivePurpose.history,
            carbonDirection: carbon ? CarbonDirection.sent : null,
          ),
          ownBare: me,
        );
        final row = (await db.messagesDao.messageWithStanzaId(room, id))!;
        expect(row.incoming, isFalse);
        expect(row.privateRecipient, (room: room, nick: 'Alice', identity: ''));
        expect(
          (await reply(target: (id: id, author: 'me', body: 'past'))).queued,
          isFalse,
        );
      }
      expect(sent, isEmpty);
    },
  );

  test(
    'an unclassified pre-upgrade row cannot authorize a broadcast',
    () async {
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: room,
          sender: '$room/Alice',
          body: 'private',
          incoming: true,
          stanzaId: const Value('original'),
        ),
      );
      expect((await reply()).failureReason, l.privateRecipientUnavailable);
      await db.messagesDao.setRoomStanzaId(room, 'original', 'collision');
      expect(
        (await db.messagesDao.messageWithStanzaId(
          room,
          'original',
        ))?.roomStanzaId,
        isEmpty,
      );
      expect(sent, isEmpty);
    },
  );

  test(
    'a nickname without a verified identity cannot authorize a private send',
    () async {
      const nickname = (room: room, nick: 'Alice', identity: '');
      final pm = decodeRecipient(room, nickname.encode());
      expect(pm?.nick, 'Alice');
      expect(pm?.verified, isFalse);
      await expectLater(
        resolveRoomRecipient(db, room, group: true, selected: pm),
        throwsA(RoomSendFailure.recipient),
      );
      expect((await db.conversationsDao.getChat(room))!.lastReadId, isNull);
      await receive();
      expect(
        (await db.messagesDao.watchMessages(room).first).single.silentHistory,
        isFalse,
      );
    },
  );

  test('private drafts retain identity and cannot be handed off as normal room text', () async {
    final route = alice.encode();
    await db.draftsDao.setXmppDraft(room, 'one', route: route);
    expect(await db.draftsDao.draft(room), isNull);
    expect(await db.draftsDao.xmppDraft(room), (text: 'one', route: route));
    await db.draftsDao.clearSentDraft(room, 'one');
    await db.draftsDao.clearSentDraft(room, 'one', route: 'wrong');
    expect((await db.draftsDao.xmppDraft(room))?.text, 'one');
    await db.draftsDao.clearSentDraft(room, 'one', route: route);
    expect(await db.draftsDao.xmppDraft(room), isNull);
    await db.draftsDao.restoreUnsentDraft(room, 'original', route: route);
    expect(await db.draftsDao.xmppDraft(room), (
      text: 'original',
      route: route,
    ));
    await db.draftsDao.setXmppDraft(room, '');
    expect(await db.draftsDao.xmppDraft(room), isNull);
  });

  test(
    'occupant ID requires room support and live, joined membership',
    () async {
      final service = session.xmpp..occupy(null, 'stable');
      final roster = service.membership;
      expect(
        roster.privateIdentity(room, null, occupantId: 'spoofed'),
        isEmpty,
      );
      expect(await roster.privateRecipient(room, 'Alice'), isNull);
      roster.updatePolicy(
        room,
        RoomInformation(
          jid: JID.fromString(room),
          name: 'Room',
          features: [occupantIdXmlns],
        ),
      );
      final selected = (await roster.privateRecipient(room, 'Alice'))!;
      expect(selected.identity, 'id:stable');
      await receive(identity: 'id:stable');
      expect((await reply()).sent, isTrue);
      service.occupy(null, 'changed');
      expect((await reply()).sent, isFalse);
      service.live.joined = false;
      expect(await roster.privateRecipient(room, 'Alice'), isNull);
      expectPm(sent.single);
    },
  );

  test(
    'upload revalidates after PUT and retry stays bound to original recipient',
    () async {
      session.xmpp.httpFiles.onUpload = () =>
          session.xmpp.occupy('b@example.org');
      final result = await session
          .service(selected: alice)
          .sendAttachmentBytes(
            [1],
            fileName: 'a.txt',
            progress: (_, _, _) {},
            l10n: l,
          );
      expect(result.failureReason, l.privateRecipientUnavailable);
      final failed = mapXmppMessage(
        (await db.messagesDao.watchMessages(room).first).single,
      );
      expect(failed.privateRecipient, alice);
      expect(failed.sendStatus, MessageSendStatus.sendFailed);
      expect(await session.service().retry(failed, l), isFalse);
      expect(sent, isEmpty);
      session.xmpp.occupy();
      expect(await session.service().retry(failed, l), isTrue);
      expectPm(sent.single);
    },
  );

  test(
    'database restart binds queued quote and file to original identity',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/account.db');
      await db.close();
      db = AccountDatabase(NativeDatabase(file));
      session = _Session(db);
      await db.conversationsDao.upsertChat(room, isGroup: true, mucNick: 'me');
      await receive();
      final box = Outbox(XmppDelivery(session, db), db);
      await box.submit(room, const TextContent('answer'), l, reply: quote);
      await box.submit(
        room,
        AttachmentContent([1, 2, 3], fileName: 'a.txt'),
        l,
        privateRecipient: alice.encode(),
      );
      box.close();
      await db.close();
      db = AccountDatabase(NativeDatabase(file));
      session = _Session(db)..outboxReady = true;
      sent = session.xmpp.connection.sent;
      final timeline = XmppTimeline(db, session.xmpp, room);
      final rows = await timeline.watch().first;
      expect(
        rows
            .where((row) => row.queueToken != null)
            .map((row) => row.privateRecipient),
        [alice, alice],
      );
      final restored = Outbox(XmppDelivery(session, db), db);
      addTearDown(restored.close);
      session.xmpp.occupy('replacement@example.org');
      await restored.drain();
      expect(sent, isEmpty);
      final failed = await timeline.watch().first;
      final jobs = failed.where((row) => row.queueToken != null).toList();
      expect(jobs, hasLength(2));
      expect(
        jobs.every((row) => row.sendStatus == MessageSendStatus.sendFailed),
        isTrue,
      );
      await expectLater(
        restored.retryPending(room, jobs.first.queueToken!, confirm),
        throwsA(RoomSendFailure.recipient),
      );
      expect(
        await db.outboxDao.failed(room, jobs.first.queueToken!),
        isNotNull,
      );
      session.xmpp.occupy();
      await restored.drain();
      expect(sent, isEmpty);
      for (final job in jobs) {
        expect(
          await restored.retryPending(room, job.queueToken!, confirm),
          isTrue,
        );
      }
      await db.outboxDao.watchPending(room).firstWhere((rows) => rows.isEmpty);
      await restored.drain();
      expect(sent, hasLength(2));
      sent.forEach(expectPm);
      expect(await db.outboxDao.hasPending(room), isFalse);
    },
  );

  test('unbound quotes and invalid private routes never replay', () async {
    final box = Outbox(XmppDelivery(session, db), db);
    addTearDown(box.close);
    session.outboxReady = true;
    for (final route in ['Alice', null, 'invalid']) {
      await db.outboxDao.enqueue(
        outgoingJob(
          room,
          'queued',
          'answer',
          pm: route,
          replyId: quote.id,
          replyAuthor: quote.author,
          replyBody: quote.body,
        ).copyWith(isGroup: true, track: Value(Track.none.stored)),
      );
      await box.drain();
      expect(await db.outboxDao.failed(room, 'queued'), isNotNull);
      await db.outboxDao.clearOutbox(room);
    }
    expect(sent, isEmpty);
  });
}
