// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:xml/xml.dart' show XmlElement;

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/chat/message_archive.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/control_policy.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/protocols/xmpp/timeline.dart';

const _me = 'me@example.org';
const _peer = 'alice@example.org';
const _room = 'room@conference.example.org';
final _start = DateTime.utc(2026, 1, 1);
DateTime _at(int minute) => _start.add(Duration(minutes: minute));

class _Database extends AccountDatabase {
  _Database() : super(NativeDatabase.memory());

  late final _conversations = _Conversations(this);
  @override
  _Conversations get conversationsDao => _conversations;
  set beforeUnread(Future<void> Function()? hook) =>
      conversationsDao.beforeUnread = hook;
}

class _Conversations extends ConversationsDao {
  _Conversations(super.db);
  Future<void> Function()? beforeUnread;

  @override
  Future<void> markChatUnread(
    String chatJid, {
    required DateTime arrivedAt,
    bool mentionsMe = false,
  }) async {
    await beforeUnread?.call();
    await super.markChatUnread(
      chatJid,
      arrivedAt: arrivedAt,
      mentionsMe: mentionsMe,
    );
  }
}

class _Outbox extends Fake implements Outbox {
  final replies = <String?>[];

  @override
  Future<void> onMessage({
    required String conversationId,
    required String? eventId,
    required String body,
    String thread = '',
    String parent = '',
    String? directPeer,
  }) async => replies.add(eventId);
}

class _Mam extends MessageArchiveManagementManager {
  late Future<MamQueryResult> Function(JID, JID?, void Function(XmppEvent))
  page;

  @override
  Future<Result<MAMError, MamQueryResult>> requestMessages(
    JID archive, {
    JID? withJid,
    DateTime? start,
    DateTime? end,
    String? rsmAfter,
    String? rsmBefore,
    String? beforeId,
    String? afterId,
    List<String>? ids,
    int? pageSize,
    void Function(XmppEvent)? onResult,
  }) async => Result(await page(archive, withJid, onResult!));
}

class _Markers extends Fake implements MessageManager {
  final sent = <(String, String, String, String?)>[];

  @override
  Future<void> sendMessage(
    JID to,
    TypedMap<StanzaHandlerExtension> extensions, {
    String type = 'chat',
    bool shouldEncrypt = true,
    bool forceEncryption = false,
  }) async {
    final marker = extensions.get<ChatMarkerData>()!;
    sent.add((to.toString(), type, marker.id, marker.sender?.toString()));
  }
}

class _Wire extends Fake implements XmppConnection {
  final messages = _Markers();
  final sent = <Stanza>[];
  final details = <StanzaDetails>[];

  @override
  T? getManagerById<T extends XmppManagerBase>(String id) =>
      id == messageManager ? messages as T : null;

  @override
  Future<XMLNode?> sendStanza(StanzaDetails details) async {
    this.details.add(details);
    sent.add(details.stanza);
    return null;
  }
}

pqo.Omemo2EncryptedMessage _pqPayload() => pqo.Omemo2EncryptedMessage(
  sid: 1,
  keysByJid: {
    'alice@example.org': [
      pqo.Omemo2Key(rid: 2, data: utf8.encode('wrap'), kex: false),
    ],
  },
  payload: utf8.encode('ciphertext'),
  commit: Uint8List(64)..fillRange(0, 64, 1),
);

class _Pq extends Fake implements PqOmemoManager {
  bool blocked = false;

  final calls =
      <
        ({
          List<String> recipients,
          String to,
          String? body,
          List<XmlElement> content,
          bool acceptEmpty,
        })
      >[];

  @override
  bool get ready => true;

  @override
  Future<PqSendResult> encrypt({
    required List<String> recipients,
    required String to,
    String? body,
    List<XmlElement> extraContent = const [],
    bool acceptEmpty = false,
    Map<String, Set<int>>? reviewed,
  }) async {
    calls.add((
      recipients: recipients,
      to: to,
      body: body,
      content: extraContent,
      acceptEmpty: acceptEmpty,
    ));
    if (blocked) {
      return const PqSendResult.blocked(PqBlockReason.noTrustedDevice);
    }
    return PqSendResult.sent(_pqPayload());
  }
}

class _Service extends XmppService {
  _Service({PqOmemoManager? pq, super.accountDb}) : super(pqOmemo: pq);

  final mam = _Mam();
  final receipts = <(String, String)>[];
  @override
  final _Wire connection = _Wire();
  List<(String, String, String?)> get displayed => [
    for (final marker in connection.messages.sent)
      (marker.$1, marker.$3, marker.$4),
  ];
  final room = RoomState(
    roomJid: JID.fromString(_room),
    joined: true,
    nick: 'me',
  );

  @override
  Future<RoomState?> groupChatState(String roomJid) async =>
      roomJid == _room ? room : null;

  @override
  String get myJid => _me;

  @override
  ConnectionStatus state = ConnectionStatus.connected;

  @override
  MessageArchive get archive {
    final epoch = connectionEpoch;
    return MessageArchive(
      mam,
      JID.fromString(_me),
      accountAvailable: true,
      isCurrent: () =>
          state == ConnectionStatus.connected && connectionEpoch == epoch,
      onResult: receiveMessageEvent,
      onReceipts: (run) {
        for (final receipt in run.receipts.takePending()) {
          receipts.add((receipt.to.toString(), receipt.id));
        }
      },
    );
  }

  @override
  Future<void> sendDeliveryReceipt(
    JID to,
    String id, {
    List<String> namespaces = const [deliveryXmlns],
    String type = 'chat',
    ControlEventTransport transport = ControlEventTransport.plaintext,
  }) async {
    receipts.add(('$to', id));
  }

  @override
  Future<List<String>> encryptionMembers(String room) async => const [
    'alice@example.org',
  ];
}

class _Session extends Fake implements XmppSession {
  _Session({PqOmemoManager? pq}) {
    xmpp = _Service(pq: pq, accountDb: db);
  }

  @override
  final _Database db = _Database();
  @override
  late final _Service xmpp;
  @override
  final visibility = ConversationVisibility()..foreground = false;
  @override
  late final messages = XmppMessageStore(db);
  @override
  final _Outbox outbox = _Outbox();
  @override
  StoredAccount get account =>
      const StoredAccount(id: 'account', config: XmppConfig(_me, '', null));
}

class _Inbound extends XmppInbound {
  _Inbound(super.session);
  final alerts = <(String, String)>[];
  final messages = <InboundMessage>[];

  @override
  Future<bool> storeMessage(InboundMessage message, ArchiveBatch? batch) {
    messages.add(message);
    return super.storeMessage(message, batch);
  }

  @override
  Future<void> post(String chatJid, String title, String body) async =>
      alerts.add((chatJid, body));
}

MessageEvent _message(
  String id, {
  int? minute,
  bool sent = false,
  bool self = false,
  bool carbon = false,
  bool markable = false,
  String? roomNick,
  String? origin,
  String? to,
  Object? error,
  String query = 'auto',
}) => MessageEvent(
  JID.fromString(
    roomNick != null
        ? '$_room/$roomNick'
        : sent || self
        ? '$_me/pc'
        : '$_peer/phone',
  ),
  JID.fromString(to ?? (sent && !self ? _peer : '$_me/phone')),
  error != null,
  TypedMap<StanzaHandlerExtension>.fromList([
    MessageBodyData(id),
    if (markable) const MarkableData(true),
    if (origin != null) StableIdData(origin, const []),
    if (minute != null)
      MAMData(
        query,
        DelayedDeliveryData(
          JID.fromString(roomNick == null ? _me : _room),
          _at(minute),
        ),
        archiveId: 'archive-$id',
      ),
    if (carbon)
      CarbonsData(
        true,
        direction: sent ? CarbonDirection.sent : CarbonDirection.received,
      ),
    const MessageDeliveryReceiptData(true),
  ]),
  id: id,
  type: roomNick == null ? 'chat' : 'groupchat',
  encryptionError: error,
);

void main() {
  late _Session session;
  late _Service xmpp;
  late _Inbound inbound;
  late _Database db;
  late List<String?> cursors;

  setUp(() async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    session = _Session();
    db = session.db;
    xmpp = session.xmpp;
    inbound = _Inbound(session);
    xmpp.inboundSink = inbound;
    cursors = [];
    await db.metadataDao.setMetaValue('trusted:$_peer', '1');
  });
  tearDown(() async {
    await inbound.dispose();
    await db.close();
  });

  Future<int?> pull() => xmpp.catchUpHistory(
    afterId: 'prior',
    saveCursor: (id, timestamp) async => cursors.add(id),
  );

  Future<int?> archive(List<XmppEvent> events) {
    xmpp.mam.page = (_, _, deliver) async {
      events.forEach(deliver);
      return MamQueryResult(count: events.length, complete: true, last: 'end');
    };
    return pull();
  }

  Future<void> read(String id, {String chat = _peer}) async {
    final message = (await db.messagesDao.messageWithStanzaId(chat, id))!;
    await XmppMessaging(
      session,
      chat,
      XmppSendOptions(isGroup: chat == _room),
    ).markRead(mapXmppMessage(message));
  }

  Future<void> join() async {
    await session.messages.syncChat(_room, isGroup: true, mucNick: 'me');
    await db.conversationsDao.updateRoomEncryption(_room, 'me', true);
    xmpp.membership.updatePolicy(
      _room,
      RoomInformation(
        jid: xmpp.room.roomJid,
        name: 'Room',
        features: const ['muc_membersonly', 'muc_nonanonymous'],
      ),
    );
  }

  Future<_Pq> usePqSession() async {
    final pq = _Pq();
    await inbound.dispose();
    await db.close();
    session = _Session(pq: pq);
    db = session.db;
    xmpp = session.xmpp;
    inbound = _Inbound(session);
    xmpp.inboundSink = inbound;
    cursors = [];
    await db.metadataDao.setMetaValue('trusted:$_peer', '1');
    return pq;
  }

  test('arrival in the open chat is unread until layout; marker only for the new interval', () async {
    session.visibility
      ..foreground = true
      ..show(
        const ChatRef(accountId: 'account', conversationId: _peer).key,
        atLatest: true,
      );
    await xmpp.receiveMessageEvent(_message('one', markable: true));
    await xmpp.receiveMessageEvent(_message('two', markable: true));
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 2);
    await Future.wait([read('one'), read('one')]);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    await xmpp.receiveMessageEvent(_message('not markable'));
    await read('not markable');
    await read('two');
    expect(xmpp.displayed, [(_peer, 'one', null)]);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
  });

  test('settings, blocking and stranger trust suppress markers without a later historical resend', () async {
    xmpp.sendReadReceipts = false;
    await xmpp.receiveMessageEvent(_message('disabled', markable: true));
    await read('disabled');
    xmpp.sendReadReceipts = true;
    await read('disabled');
    await xmpp.receiveMessageEvent(_message('blocked', markable: true));
    await db.contactsDao.addBlocked(_peer);
    await read('blocked');
    await db.contactsDao.removeBlocked(_peer);
    await db.metadataDao.deleteMetaValue('trusted:$_peer');
    await xmpp.receiveMessageEvent(_message('stranger', markable: true));
    await read('stranger');
    await db.metadataDao.setMetaValue('trusted:$_peer', '1');
    await read('stranger');
    expect(xmpp.displayed, isEmpty);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
  });

  test('silent manual history becomes unread only once on real catch-up, never once seen', () async {
    xmpp.mam.page = (_, _, deliver) async {
      deliver(_message('first', minute: 1, markable: true));
      deliver(_message('next', minute: 2, markable: true));
      return const MamQueryResult(count: 2, complete: true);
    };
    await xmpp.archive.fetchHistory(JID.fromString(_peer));
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
    expect(inbound.alerts, isEmpty);
    await read('first');
    await archive([_message('first', minute: 1), _message('next', minute: 2)]);
    await xmpp.receiveMessageEvent(_message('next'));
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    expect(inbound.alerts, [(_peer, 'next')]);
    expect(xmpp.displayed, isEmpty);
    await read('next');
    expect(xmpp.displayed, [(_peer, 'next', null)]);
  });

  test(
    'manual history upgrades on live delivery with one unread and alert',
    () async {
      xmpp.mam.page = (_, _, deliver) async {
        deliver(_message('first', minute: 1, markable: true));
        deliver(_message('next', minute: 2, markable: true));
        return const MamQueryResult(count: 2, complete: true);
      };
      await xmpp.archive.fetchHistory(JID.fromString(_peer));
      await read('first');
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
      expect(inbound.alerts, isEmpty);
      await xmpp.receiveMessageEvent(_message('next'));
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
      expect(inbound.alerts, [(_peer, 'next')]);
      expect(xmpp.displayed, isEmpty);
      // Catch-up and live replay must not count or notify the upgrade twice.
      await archive([
        _message('first', minute: 1),
        _message('next', minute: 2),
      ]);
      await xmpp.receiveMessageEvent(_message('next'));
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
      expect(inbound.alerts, [(_peer, 'next')]);
      expect(xmpp.displayed, isEmpty);
      await read('next');
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
      expect(xmpp.displayed, [(_peer, 'next', null)]);
    },
  );

  test('only verified sent carbons and account catch-up advance own reads; targets may arrive later', () async {
    ChatMarkerEvent own(
      String id, {
      String from = _me,
      String? source,
      CarbonDirection? direction,
    }) => ChatMarkerEvent(
      JID.fromString('$from/phone'),
      ChatMarker.displayed,
      id,
      to: JID.fromString(_peer),
      messageType: 'chat',
      archive: source == null ? null : JID.fromString(source),
      carbonDirection: direction,
    );
    await archive([
      own('one', source: _me),
      _message('one', minute: 1),
      _message('two', minute: 2),
    ]);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    await xmpp.receiveMessageEvent(own('two'));
    await xmpp.receiveMessageEvent(
      own('two', direction: CarbonDirection.received),
    );
    await xmpp.receiveMessageEvent(
      own('two', from: 'mallory@example.org', direction: CarbonDirection.sent),
    );
    await archive([own('two', source: _room)]);
    await xmpp.receiveMessageEvent(
      own('two', source: _me),
      ArchiveBatch(ArchivePurpose.history),
    );
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    await xmpp.receiveMessageEvent(own('two', direction: CarbonDirection.sent));
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
    expect(xmpp.displayed, isEmpty);
    await read('two');
    expect(xmpp.displayed, isEmpty);
  });

  test(
    'remote direct displayed validates recipient, direction and conversation',
    () async {
      await archive([_message('out', sent: true, minute: 1)]);
      Future<void> marker(String to, {String type = 'chat'}) =>
          xmpp.receiveMessageEvent(
            ChatMarkerEvent(
              JID.fromString('$_peer/phone'),
              ChatMarker.displayed,
              'out',
              messageType: type,
              to: JID.fromString(to),
            ),
          );
      await marker('wrong@example.org');
      await marker(_me, type: 'groupchat');
      expect(
        (await db.messagesDao.messageWithStanzaId(_peer, 'out'))!.sendStatus,
        MessageSendStatus.send,
      );
      await marker(_me);
      expect(
        (await db.messagesDao.messageWithStanzaId(_peer, 'out'))!.sendStatus,
        MessageSendStatus.sendDisplayed,
      );
    },
  );

  test('room markers prefer room ID, require the author without it and never name a PM', () async {
    await join();
    await db.conversationsDao.setTrackOverride(_room, Track.none);
    Future<void> receive(String id, {String? roomId, bool pm = false}) async {
      await inbound.storeMessage(
        InboundMessage(
          from: JID.fromString('$_room/Alice'),
          type: pm ? 'chat' : 'groupchat',
          body: 'text',
          stanzaId: id,
          roomStanzaId: roomId,
        ),
        null,
      );
    }

    await receive('first', roomId: 'server');
    await receive('pm', pm: true);
    await read('pm', chat: _room);
    await receive('fallback');
    await read('fallback', chat: _room);
    await receive('pm2', pm: true);
    await read('pm2', chat: _room);
    expect(xmpp.displayed, [
      (_room, 'server', null),
      (_room, 'fallback', '$_room/Alice'),
    ]);
    await receive('last');
    Future<void> reflect(String? nick, {String? reader = _me}) =>
        xmpp.receiveMessageEvent(
          ChatMarkerEvent(
            JID.fromString('$_room/me'),
            ChatMarker.displayed,
            'last',
            sender: nick == null ? null : JID.fromString('$_room/$nick'),
            roomReader: reader == null ? null : JID.fromString(reader),
            messageType: 'groupchat',
          ),
        );
    await reflect(null);
    await reflect('Bob');
    await reflect('Alice', reader: null);
    expect((await db.conversationsDao.getChat(_room))!.unreadCount, 1);
    await reflect('Alice');
    expect((await db.conversationsDao.getChat(_room))!.unreadCount, 0);
  });

  test(
    'protected group keeps the local read and sends no plaintext marker',
    () async {
      await join();
      await inbound.storeMessage(
        InboundMessage(
          from: JID.fromString('$_room/Alice'),
          type: 'groupchat',
          body: 'secret',
          stanzaId: 'protected',
          roomStanzaId: 'server-protected',
          track: Track.omemo,
          markable: true,
        ),
        null,
      );
      final row = (await db.messagesDao.messageWithStanzaId(
        _room,
        'protected',
      ))!;
      expect((await db.conversationsDao.getChat(_room))!.unreadCount, 1);
      expect(xmpp.sendReadReceipts, isTrue);
      await read('protected', chat: _room);
      final chat = (await db.conversationsDao.getChat(_room))!;
      expect(chat.unreadCount, 0);
      expect(chat.lastReadId, row.id);
      expect(chat.lastReadAt, row.timestamp);
      expect(xmpp.displayed, isEmpty);
    },
  );

  test('protected messages and unknown group policy never send a plaintext marker', () async {
    await join();
    Future<Message> receive(String id, {String? roomId, Track? track}) async {
      await inbound.storeMessage(
        InboundMessage(
          from: JID.fromString('$_room/Alice'),
          type: 'groupchat',
          body: id,
          stanzaId: id,
          roomStanzaId: roomId,
          track: track,
        ),
        null,
      );
      return (await db.messagesDao.messageWithStanzaId(_room, id))!;
    }

    Future<void> expectLocalRead(Message row) async {
      final chat = (await db.conversationsDao.getChat(_room))!;
      expect(chat.unreadCount, 0);
      expect(chat.lastReadId, row.id);
      expect(chat.lastReadAt, row.timestamp);
    }

    // A protected row in a plaintext room: gate on the message's own state.
    await db.conversationsDao.setTrackOverride(_room, Track.none);
    await inbound.storeMessage(
      InboundMessage(
        from: JID.fromString('$_room/Alice'),
        type: 'groupchat',
        body: 'mixed',
        stanzaId: 'mixed',
        roomStanzaId: 'server-mixed',
        track: Track.omemo,
      ),
      null,
    );
    final mixed = (await db.messagesDao.messageWithStanzaId(_room, 'mixed'))!;
    await read('mixed', chat: _room);
    await expectLocalRead(mixed);
    expect(xmpp.displayed, isEmpty);

    // A recorded protection that is neither plaintext nor a known track is
    // unknown policy: keep the read local.
    await db.conversationsDao.setTrackOverride(_room, Track.none);
    final unknownRow = await receive('unknown-row', roomId: 'server-unknown');
    await db.customStatement(
      "UPDATE messages SET enc_mode='mystery' WHERE id=?",
      [unknownRow.id],
    );
    await read('unknown-row', chat: _room);
    await expectLocalRead(unknownRow);
    expect(xmpp.displayed, isEmpty);

    // A corrupt room override is unknown even when the global default is
    // explicitly plaintext.
    await globalDatabase.preferencesDao.setGlobalTrack(Track.none);
    await db.customStatement(
      "UPDATE chats SET track_override='mystery' WHERE jid=?",
      [_room],
    );
    final corruptRow = await receive('corrupt-row', roomId: 'server-corrupt');
    await read('corrupt-row', chat: _room);
    await expectLocalRead(corruptRow);
    expect(xmpp.displayed, isEmpty);

    // An explicit plaintext override with a plaintext row may send its marker.
    await db.conversationsDao.setTrackOverride(_room, Track.none);
    final allowedRow = await receive('allowed-row', roomId: 'server-allowed');
    await read('allowed-row', chat: _room);
    await expectLocalRead(allowedRow);
    expect(xmpp.displayed, [(_room, 'server-allowed', null)]);

    // The room's own track protects even a row that was stored as plaintext.
    await db.conversationsDao.setTrackOverride(_room, Track.omemo);
    final roomProtected = await receive(
      'room-protected',
      roomId: 'server-room-protected',
    );
    await read('room-protected', chat: _room);
    await expectLocalRead(roomProtected);
    expect(xmpp.displayed, [(_room, 'server-allowed', null)]);
  });

  test(
    'PQ group markers encrypt the room marker and keep the local read',
    () async {
      final pq = await usePqSession();
      await join();
      await db.conversationsDao.setTrackOverride(_room, Track.pqOmemo);
      await inbound.storeMessage(
        InboundMessage(
          from: JID.fromString('$_room/Alice'),
          type: 'groupchat',
          body: 'secret',
          stanzaId: 'pq-room',
          roomStanzaId: 'server-pq',
          track: Track.pqOmemo,
        ),
        null,
      );
      final row = (await db.messagesDao.messageWithStanzaId(_room, 'pq-room'))!;
      expect((await db.conversationsDao.getChat(_room))!.unreadCount, 1);
      await read('pq-room', chat: _room);
      final chat = (await db.conversationsDao.getChat(_room))!;
      expect(chat.unreadCount, 0);
      expect(chat.lastReadId, row.id);
      expect(xmpp.displayed, isEmpty);
      final call = pq.calls.single;
      expect(call.to, _room);
      expect(call.recipients, ['alice@example.org']);
      expect(call.body, isNull);
      final content = call.content.map((e) => e.toXmlString()).join();
      expect(content, contains('displayed'));
      expect(content, contains(chatMarkersXmlns));
      expect(content, contains("id='server-pq'"));
      final stanza = xmpp.connection.sent.single;
      expect(stanza.to, _room);
      expect(stanza.type, 'groupchat');
      expect(stanza.firstTag('displayed'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.firstTag('store'), isNotNull);
    },
  );

  test(
    'PQ direct markers encrypt instead of using the legacy plaintext path',
    () async {
      final pq = await usePqSession();
      await db.conversationsDao.setTrackOverride(_peer, Track.pqOmemo);
      await xmpp.receiveMessageEvent(_message('one', markable: true));
      final row = (await db.messagesDao.messageWithStanzaId(_peer, 'one'))!;
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
      await read('one');
      final chat = (await db.conversationsDao.getChat(_peer))!;
      expect(chat.unreadCount, 0);
      expect(chat.lastReadId, row.id);
      expect(xmpp.displayed, isEmpty);
      final call = pq.calls.single;
      expect(call.to, _peer);
      expect(call.recipients, [_peer]);
      expect(call.body, isNull);
      expect(
        call.content.map((e) => e.toXmlString()).join(),
        contains("id='one'"),
      );
      final stanza = xmpp.connection.sent.single;
      expect(stanza.to, _peer);
      expect(stanza.type, 'chat');
      expect(stanza.firstTag('displayed'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.firstTag('store'), isNotNull);
    },
  );

  test('PQ direct retraction is encrypted and marks the local row', () async {
    final pq = await usePqSession();
    await db.conversationsDao.setTrackOverride(_peer, Track.pqOmemo);
    await session.messages.insertMessage(
      MessagesCompanion.insert(
        chatJid: _peer,
        sender: 'me',
        body: 'secret',
        incoming: false,
        stanzaId: const Value('pq-target'),
        encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
      ),
    );
    final ok = await XmppMessaging(
      session,
      _peer,
      const XmppSendOptions(),
    ).retractMessage('pq-target');
    expect(ok, isTrue);
    final call = pq.calls.single;
    expect(call.to, _peer);
    expect(call.body, messageRetractionFallback);
    final content = call.content.map((e) => e.toXmlString()).join();
    expect(content, contains('retract'));
    expect(content, contains('fallback'));
    expect(content, contains('pq-target'));
    final stanza = xmpp.connection.sent.single;
    expect(stanza.type, 'chat');
    expect(stanza.firstTag('retract'), isNull);
    expect(stanza.firstTag('body')?.innerText(), pqo.omemo2FallbackBody);
    expect(stanza.firstTag('encrypted'), isNotNull);
    expect(stanza.firstTag('store'), isNotNull);
    expect(
      (await db.messagesDao.messageWithStanzaId(_peer, 'pq-target'))!.retracted,
      isTrue,
    );
  });

  test(
    'blocked PQ retraction sends nothing and does not mark locally',
    () async {
      final pq = await usePqSession();
      await db.conversationsDao.setTrackOverride(_peer, Track.pqOmemo);
      pq.blocked = true;
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _peer,
          sender: 'me',
          body: 'secret',
          incoming: false,
          stanzaId: const Value('pq-blocked'),
          encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
        ),
      );
      final ok = await XmppMessaging(
        session,
        _peer,
        const XmppSendOptions(),
      ).retractMessage('pq-blocked');
      expect(ok, isFalse);
      expect(xmpp.connection.sent, isEmpty);
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'pq-blocked',
        ))!.retracted,
        isFalse,
      );
    },
  );

  test(
    'PQ group retraction targets the room stanza id inside the envelope',
    () async {
      final pq = await usePqSession();
      await join();
      await db.conversationsDao.setTrackOverride(_room, Track.pqOmemo);
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _room,
          sender: 'me',
          body: 'room message',
          incoming: false,
          stanzaId: const Value('origin-room'),
          roomStanzaId: const Value('server-room'),
          encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
        ),
      );
      final ok = await XmppMessaging(
        session,
        _room,
        const XmppSendOptions(isGroup: true),
      ).retractMessage('origin-room');
      expect(ok, isTrue);
      final call = pq.calls.single;
      expect(call.to, _room);
      expect(call.recipients, ['alice@example.org']);
      expect(call.body, messageRetractionFallback);
      expect(
        call.content.map((e) => e.toXmlString()).join(),
        contains('server-room'),
      );
      final stanza = xmpp.connection.sent.single;
      expect(stanza.type, 'groupchat');
      expect(stanza.firstTag('retract'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.firstTag('store'), isNotNull);
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _room,
          'origin-room',
        ))!.retracted,
        isTrue,
      );
    },
  );

  test(
    'retracting an encrypted original on a plaintext track is refused',
    () async {
      await db.conversationsDao.setTrackOverride(_peer, Track.none);
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _peer,
          sender: 'me',
          body: 'old protected message',
          incoming: false,
          stanzaId: const Value('old-protected'),
          encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
        ),
      );
      final ok = await XmppMessaging(
        session,
        _peer,
        const XmppSendOptions(),
      ).retractMessage('old-protected');
      expect(ok, isFalse);
      expect(xmpp.connection.sent, isEmpty);
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'old-protected',
        ))!.retracted,
        isFalse,
      );
    },
  );

  test('plaintext retraction keeps the existing outer stanza', () async {
    await db.conversationsDao.setTrackOverride(_peer, Track.none);
    await session.messages.insertMessage(
      MessagesCompanion.insert(
        chatJid: _peer,
        sender: 'me',
        body: 'plain message',
        incoming: false,
        stanzaId: const Value('plain-target'),
      ),
    );
    final ok = await XmppMessaging(
      session,
      _peer,
      const XmppSendOptions(),
    ).retractMessage('plain-target');
    expect(ok, isTrue);
    final stanza = xmpp.connection.sent.single;
    expect(stanza.firstTag('retract')?.attributes['id'], 'plain-target');
    expect(stanza.firstTag('fallback'), isNotNull);
    expect(stanza.firstTag('body')?.innerText(), messageRetractionFallback);
    expect(stanza.firstTag('encrypted'), isNull);
    expect(
      (await db.messagesDao.messageWithStanzaId(
        _peer,
        'plain-target',
      ))!.retracted,
      isTrue,
    );
  });

  test(
    'legacy OMEMO retraction asks the stack to encrypt the fallback body',
    () async {
      await db.conversationsDao.setTrackOverride(_peer, Track.omemo);
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _peer,
          sender: 'me',
          body: 'legacy protected message',
          incoming: false,
          stanzaId: const Value('omemo-target'),
          encMode: Value(EncModeToken.forOutgoing(Track.omemo).wire),
        ),
      );
      final ok = await XmppMessaging(
        session,
        _peer,
        const XmppSendOptions(),
      ).retractMessage('omemo-target');
      expect(ok, isTrue);
      final details = xmpp.connection.details.single;
      expect(details.forceEncryption, isTrue);
      expect(
        details.stanza.firstTag('retract')?.attributes['id'],
        'omemo-target',
      );
      expect(details.stanza.firstTag('fallback'), isNotNull);
      expect(
        details.stanza.firstTag('body')?.innerText(),
        messageRetractionFallback,
      );
      expect(details.stanza.firstTag('encrypted'), isNull);
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'omemo-target',
        ))!.retracted,
        isTrue,
      );
    },
  );

  test('legacy OMEMO group retraction keys to the room members', () async {
    await join();
    await db.conversationsDao.setTrackOverride(_room, Track.omemo);
    await session.messages.insertMessage(
      MessagesCompanion.insert(
        chatJid: _room,
        sender: 'me',
        body: 'legacy room message',
        incoming: false,
        stanzaId: const Value('origin-omemo'),
        roomStanzaId: const Value('server-omemo'),
        encMode: Value(EncModeToken.forOutgoing(Track.omemo).wire),
      ),
    );
    final ok = await XmppMessaging(
      session,
      _room,
      const XmppSendOptions(isGroup: true),
    ).retractMessage('origin-omemo');
    expect(ok, isTrue);
    final details = xmpp.connection.details.single;
    expect(details.forceEncryption, isTrue);
    expect(details.omemoRecipientJids, ['alice@example.org']);
    expect(details.stanza.type, 'groupchat');
    expect(
      details.stanza.firstTag('retract')?.attributes['id'],
      'server-omemo',
    );
    expect(details.stanza.firstTag('encrypted'), isNull);
  });

  test(
    'unauthenticated markers cannot mark a PQ-protected outgoing message',
    () async {
      await session.messages.syncChat(_peer);
      // The chat preference alone is not protection evidence for a row.
      await db.conversationsDao.setTrackOverride(_peer, Track.pqOmemo);
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _peer,
          sender: 'me',
          body: 'secret',
          incoming: false,
          stanzaId: const Value('pq-out'),
          sendStatus: const Value(MessageSendStatus.send),
          encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
        ),
      );
      final bare = ChatMarkerEvent(
        JID.fromString('$_peer/phone'),
        ChatMarker.displayed,
        'pq-out',
        to: JID.fromString(_me),
        messageType: 'chat',
      );
      await xmpp.receiveMessageEvent(bare);
      expect(
        (await db.messagesDao.messageWithStanzaId(_peer, 'pq-out'))!.sendStatus,
        MessageSendStatus.send,
      );
      await xmpp.receiveMessageEvent(
        ChatMarkerEvent(
          JID.fromString('$_peer/phone'),
          ChatMarker.displayed,
          'pq-out',
          to: JID.fromString(_me),
          messageType: 'chat',
          authenticated: true,
        ),
      );
      expect(
        (await db.messagesDao.messageWithStanzaId(_peer, 'pq-out'))!.sendStatus,
        MessageSendStatus.sendDisplayed,
      );
      // A plaintext row is not PQ evidence and keeps accepting bare markers.
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _peer,
          sender: 'me',
          body: 'plain',
          incoming: false,
          stanzaId: const Value('plain-out'),
          sendStatus: const Value(MessageSendStatus.send),
        ),
      );
      await xmpp.receiveMessageEvent(
        ChatMarkerEvent(
          JID.fromString('$_peer/phone'),
          ChatMarker.displayed,
          'plain-out',
          to: JID.fromString(_me),
          messageType: 'chat',
        ),
      );
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'plain-out',
        ))!.sendStatus,
        MessageSendStatus.sendDisplayed,
      );
      // MAM and Carbon only prove how the server forwarded the marker; they
      // do not authenticate the peer's control element.
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _peer,
          sender: 'me',
          body: 'archive target',
          incoming: false,
          stanzaId: const Value('archive-out'),
          sendStatus: const Value(MessageSendStatus.send),
          encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
        ),
      );
      await xmpp.receiveMessageEvent(
        ChatMarkerEvent(
          JID.fromString('$_peer/phone'),
          ChatMarker.displayed,
          'archive-out',
          to: JID.fromString(_me),
          messageType: 'chat',
          archive: JID.fromString(_me),
        ),
        ArchiveBatch(ArchivePurpose.history),
      );
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'archive-out',
        ))!.sendStatus,
        MessageSendStatus.send,
      );
      await xmpp.receiveMessageEvent(
        ChatMarkerEvent(
          JID.fromString('$_peer/phone'),
          ChatMarker.displayed,
          'archive-out',
          to: JID.fromString(_me),
          messageType: 'chat',
          carbonDirection: CarbonDirection.received,
        ),
      );
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'archive-out',
        ))!.sendStatus,
        MessageSendStatus.send,
      );
      // An authenticated SCE marker remains valid when MAM forwards it.
      await xmpp.receiveMessageEvent(
        ChatMarkerEvent(
          JID.fromString('$_peer/phone'),
          ChatMarker.displayed,
          'archive-out',
          to: JID.fromString(_me),
          messageType: 'chat',
          archive: JID.fromString(_me),
          authenticated: true,
        ),
        ArchiveBatch(ArchivePurpose.history),
      );
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'archive-out',
        ))!.sendStatus,
        MessageSendStatus.sendDisplayed,
      );
    },
  );

  test('own-account direct markers still advance PQ-protected reads', () async {
    await session.messages.syncChat(_peer);
    await db.conversationsDao.setTrackOverride(_peer, Track.pqOmemo);
    for (final id in ['pq-in', 'pq-in-mam']) {
      await inbound.storeMessage(
        InboundMessage(
          from: JID.fromString('$_peer/phone'),
          type: 'chat',
          body: 'secret',
          stanzaId: id,
          track: Track.pqOmemo,
        ),
        null,
      );
    }
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 2);
    // A sent Carbon from our other device is own-account state sync.
    await xmpp.receiveMessageEvent(
      ChatMarkerEvent(
        JID.fromString('$_me/pc'),
        ChatMarker.displayed,
        'pq-in',
        to: JID.fromString(_peer),
        messageType: 'chat',
        carbonDirection: CarbonDirection.sent,
      ),
    );
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    // So is our own marker replayed through account catch-up MAM.
    await xmpp.receiveMessageEvent(
      ChatMarkerEvent(
        JID.fromString('$_me/pc'),
        ChatMarker.displayed,
        'pq-in-mam',
        to: JID.fromString(_peer),
        messageType: 'chat',
        archive: JID.fromString(_me),
      ),
      ArchiveBatch(ArchivePurpose.accountCatchUp),
    );
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
    expect(xmpp.displayed, isEmpty);
  });

  test('unauthenticated delivery receipts cannot acknowledge a PQ-protected message', () async {
    await session.messages.syncChat(_peer);
    await session.messages.insertMessage(
      MessagesCompanion.insert(
        chatJid: _peer,
        sender: 'me',
        body: 'secret',
        incoming: false,
        stanzaId: const Value('pq-receipt'),
        sendStatus: const Value(MessageSendStatus.send),
        encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
      ),
    );
    final from = JID.fromString('$_peer/phone');
    await xmpp.receiveMessageEvent(
      DeliveryReceiptReceivedEvent(
        from: from,
        to: JID.fromString('$_me/pc'),
        id: 'pq-receipt',
      ),
    );
    expect(
      (await db.messagesDao.messageWithStanzaId(
        _peer,
        'pq-receipt',
      ))!.sendStatus,
      MessageSendStatus.send,
    );
    await xmpp.receiveMessageEvent(
      DeliveryReceiptReceivedEvent(
        from: from,
        to: JID.fromString('$_me/pc'),
        id: 'pq-receipt',
        authenticated: true,
      ),
    );
    expect(
      (await db.messagesDao.messageWithStanzaId(
        _peer,
        'pq-receipt',
      ))!.sendStatus,
      MessageSendStatus.sendReceived,
    );
  });

  test(
    'MAM and Carbon receipts cannot acknowledge a PQ-protected message',
    () async {
      await session.messages.syncChat(_peer);
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _peer,
          sender: 'me',
          body: 'secret',
          incoming: false,
          stanzaId: const Value('pq-received-marker'),
          sendStatus: const Value(MessageSendStatus.send),
          encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
        ),
      );
      Future<void> received({
        bool authenticated = false,
        ArchiveBatch? batch,
        bool archive = false,
        bool carbon = false,
      }) => xmpp.receiveMessageEvent(
        ChatMarkerEvent(
          JID.fromString('$_peer/phone'),
          ChatMarker.received,
          'pq-received-marker',
          to: JID.fromString(_me),
          messageType: 'chat',
          archive: archive ? JID.fromString(_me) : null,
          carbonDirection: carbon ? CarbonDirection.received : null,
          authenticated: authenticated,
        ),
        batch,
      );
      await received(
        archive: true,
        batch: ArchiveBatch(ArchivePurpose.history),
      );
      await received(carbon: true);
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'pq-received-marker',
        ))!.sendStatus,
        MessageSendStatus.send,
      );
      await received(authenticated: true);
      expect(
        (await db.messagesDao.messageWithStanzaId(
          _peer,
          'pq-received-marker',
        ))!.sendStatus,
        MessageSendStatus.sendReceived,
      );
    },
  );

  test('unauthenticated group markers cannot acknowledge a PQ-protected room message', () async {
    await join();
    await session.messages.insertMessage(
      MessagesCompanion.insert(
        chatJid: _room,
        sender: 'me',
        body: 'room secret',
        incoming: false,
        stanzaId: const Value('pq-room-row'),
        roomStanzaId: const Value('server-pq-row'),
        sendStatus: const Value(MessageSendStatus.send),
        encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
      ),
    );
    final target = (await db.messagesDao.messageWithRoomId(
      _room,
      'server-pq-row',
    ))!;
    expect(target.encMode, EncModeToken.forOutgoing(Track.pqOmemo).wire);
    final reader = JID.fromString('$_peer/phone');
    final bare = ChatMarkerEvent(
      JID.fromString('$_room/Alice'),
      ChatMarker.displayed,
      'server-pq-row',
      roomReader: reader,
      messageType: 'groupchat',
    );
    await xmpp.receiveMessageEvent(bare);
    expect(
      decodeReadBy((await db.messagesDao.messageById(target.id))!.readBy),
      isEmpty,
    );
    await xmpp.receiveMessageEvent(
      ChatMarkerEvent(
        JID.fromString('$_room/Alice'),
        ChatMarker.displayed,
        'server-pq-row',
        roomReader: reader,
        messageType: 'groupchat',
        authenticated: true,
      ),
    );
    expect(
      decodeReadBy((await db.messagesDao.messageById(target.id))!.readBy),
      contains(_peer),
    );

    // MAM forwarding of the room marker is not authentication either.
    await session.messages.insertMessage(
      MessagesCompanion.insert(
        chatJid: _room,
        sender: 'me',
        body: 'room secret 2',
        incoming: false,
        stanzaId: const Value('pq-room-row-mam'),
        roomStanzaId: const Value('server-pq-row-mam'),
        sendStatus: const Value(MessageSendStatus.send),
        encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
      ),
    );
    final mamTarget = (await db.messagesDao.messageWithRoomId(
      _room,
      'server-pq-row-mam',
    ))!;
    ChatMarkerEvent archived({bool authenticated = false}) => ChatMarkerEvent(
      JID.fromString('$_room/Alice'),
      ChatMarker.displayed,
      'server-pq-row-mam',
      roomReader: reader,
      messageType: 'groupchat',
      archive: JID.fromString(_room),
      authenticated: authenticated,
    );
    await xmpp.receiveMessageEvent(
      archived(),
      ArchiveBatch(ArchivePurpose.roomCatchUp),
    );
    expect(
      decodeReadBy((await db.messagesDao.messageById(mamTarget.id))!.readBy),
      isEmpty,
    );
    // An authenticated SCE marker remains valid when the room archive
    // forwards it.
    await xmpp.receiveMessageEvent(
      archived(authenticated: true),
      ArchiveBatch(ArchivePurpose.roomCatchUp),
    );
    expect(
      decodeReadBy((await db.messagesDao.messageById(mamTarget.id))!.readBy),
      contains(_peer),
    );

    // Our current nickname in an archived marker is not proof that we are
    // the real reader when the MAM metadata names another account.
    await session.messages.insertMessage(
      MessagesCompanion.insert(
        chatJid: _room,
        sender: 'me',
        body: 'room secret 3',
        incoming: false,
        stanzaId: const Value('pq-room-row-nick'),
        roomStanzaId: const Value('server-pq-row-nick'),
        sendStatus: const Value(MessageSendStatus.send),
        encMode: Value(EncModeToken.forOutgoing(Track.pqOmemo).wire),
      ),
    );
    final nickTarget = (await db.messagesDao.messageWithRoomId(
      _room,
      'server-pq-row-nick',
    ))!;
    await xmpp.receiveMessageEvent(
      ChatMarkerEvent(
        JID.fromString('$_room/me'),
        ChatMarker.displayed,
        'server-pq-row-nick',
        roomReader: reader,
        messageType: 'groupchat',
        archive: JID.fromString(_room),
      ),
      ArchiveBatch(ArchivePurpose.roomCatchUp),
    );
    expect(
      decodeReadBy((await db.messagesDao.messageById(nickTarget.id))!.readBy),
      isEmpty,
    );
  });

  test('own-account group markers still advance a PQ-protected read', () async {
    await usePqSession();
    await join();
    await db.conversationsDao.setTrackOverride(_room, Track.pqOmemo);
    await inbound.storeMessage(
      InboundMessage(
        from: JID.fromString('$_room/Alice'),
        type: 'groupchat',
        body: 'secret',
        stanzaId: 'pq-room-in',
        roomStanzaId: 'server-pq-in',
        track: Track.pqOmemo,
      ),
      null,
    );
    expect((await db.conversationsDao.getChat(_room))!.unreadCount, 1);
    await xmpp.receiveMessageEvent(
      ChatMarkerEvent(
        JID.fromString('$_room/me'),
        ChatMarker.displayed,
        'server-pq-in',
        roomReader: JID.fromString(_me),
        messageType: 'groupchat',
      ),
    );
    expect((await db.conversationsDao.getChat(_room))!.unreadCount, 0);

    // A historical marker from a different own nickname is still own-account
    // state when the room's real-JID metadata identifies our account.
    await inbound.storeMessage(
      InboundMessage(
        from: JID.fromString('$_room/Alice'),
        type: 'groupchat',
        body: 'historical secret',
        stanzaId: 'pq-room-old',
        roomStanzaId: 'server-pq-old',
        track: Track.pqOmemo,
      ),
      null,
    );
    expect((await db.conversationsDao.getChat(_room))!.unreadCount, 1);
    await xmpp.receiveMessageEvent(
      ChatMarkerEvent(
        JID.fromString('$_room/oldnick'),
        ChatMarker.displayed,
        'server-pq-old',
        roomReader: JID.fromString(_me),
        messageType: 'groupchat',
        archive: JID.fromString(_room),
      ),
      ArchiveBatch(ArchivePurpose.roomCatchUp),
    );
    expect((await db.conversationsDao.getChat(_room))!.unreadCount, 0);
    expect(xmpp.displayed, isEmpty);
  });

  test(
    'protected group reaction is refused locally without a plaintext stanza',
    () async {
      await join();
      await db.conversationsDao.setTrackOverride(_room, Track.pqOmemo);
      await inbound.storeMessage(
        InboundMessage(
          from: JID.fromString('$_room/Alice'),
          type: 'groupchat',
          body: 'secret',
          stanzaId: 'reaction-target',
          roomStanzaId: 'server-reaction-target',
          track: Track.pqOmemo,
        ),
        null,
      );
      final messaging = XmppMessaging(
        session,
        _room,
        const XmppSendOptions(isGroup: true, mucEncryptable: true),
      );
      expect(await messaging.toggleReaction('reaction-target', '👍'), isFalse);
      expect(
        await db.messagesDao.allReactions(_room, 'reaction-target'),
        isEmpty,
      );
      expect(xmpp.connection.sent, isEmpty);
    },
  );

  test(
    'live, sent, received and MAM self echoes only acknowledge our local row',
    () async {
      await session.messages.syncChat(_me);
      await session.messages.insertMessage(
        MessagesCompanion.insert(
          chatJid: _me,
          sender: 'me',
          incoming: false,
          body: 'original',
          stanzaId: const Value('note'),
          sendStatus: const Value(MessageSendStatus.send),
        ),
      );
      await xmpp.receiveMessageEvent(_message('note', self: true));
      await xmpp.receiveMessageEvent(
        _message('note', self: true, sent: true, carbon: true),
      );
      await xmpp.receiveMessageEvent(
        _message('note', self: true, carbon: true),
      );
      await archive([_message('note', self: true, minute: 1)]);
      final row = (await db.messagesDao.watchMessages(_me).first).single;
      expect(row.incoming, isFalse);
      expect(row.body, 'original');
      expect(row.sendStatus, MessageSendStatus.sendReceived);
      expect((await db.conversationsDao.getChat(_me))!.unreadCount, 0);
      expect(inbound.alerts, isEmpty);
      expect(xmpp.receipts, isEmpty);
      expect(session.outbox.replies, isEmpty);
    },
  );

  for (final first in ['live', 'sent', 'received', 'mam']) {
    test(
      'another device\'s self note arrives first via $first and is kept without a reply',
      () async {
        final events = {
          'live': _message('note', self: true),
          'sent': _message('note', self: true, sent: true, carbon: true),
          'received': _message('note', self: true, carbon: true),
          'mam': _message('note', self: true, minute: 1),
        };
        for (final source in {first, ...events.keys}) {
          final event = events[source]!;
          if (source == 'mam') {
            await archive([event]);
          } else {
            await xmpp.receiveMessageEvent(event);
          }
        }
        final row = (await db.messagesDao.watchMessages(_me).first).single;
        expect(row.incoming, isTrue);
        expect(row.sender, '$_me/pc');
        expect((await db.conversationsDao.getChat(_me))!.unreadCount, 1);
        expect(inbound.alerts, [(_me, 'note')]);
        expect(
          inbound.messages.map((m) => m.carbonDirection),
          containsAll(CarbonDirection.values),
        );
        expect(xmpp.receipts, isEmpty);
        expect(session.outbox.replies, isEmpty);
      },
    );
  }

  for (final order in ['lca', 'lac', 'cal', 'cla', 'acl', 'alc']) {
    test(
      'live, received carbon, automatic archive ($order) commit only once',
      () async {
        for (final source in order.split('')) {
          if (source == 'a') {
            await archive([_message('archived', origin: 'stable', minute: 1)]);
          } else {
            await xmpp.receiveMessageEvent(
              _message(source, carbon: source == 'c', origin: 'stable'),
            );
          }
        }
        final rows = await db.messagesDao.watchMessages(_peer).first;
        expect(rows.single.stanzaId, 'stable');
        expect(rows.single.incoming, isTrue);
        expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
        expect(inbound.alerts, hasLength(1));
        expect(session.outbox.replies, order.startsWith('l') ? ['l'] : isEmpty);
        expect(xmpp.receipts, order.startsWith('c') ? isEmpty : hasLength(1));
        expect(await db.conversationsDao.getChat(_me), isNull);
      },
    );
  }

  test('new chat catch-up batches alerts; reconnect and replays respect the read boundary', () async {
    await archive([_message('old', minute: 1), _message('new', minute: 2)]);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 2);
    expect(inbound.alerts, [(_peer, 'new')]);
    expect(inbound.messages.first.archiveQueryId, 'auto');
    expect(
      inbound.messages.first.archivePurpose,
      ArchivePurpose.accountCatchUp,
    );
    await session.messages.syncChat(_peer, title: 'Alice');
    await archive([_message('old', minute: 1), _message('new', minute: 2)]);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 2);
    await db.conversationsDao.markChatRead(_peer, at: _at(3));
    await session.messages.syncChat(_peer);
    await archive([
      _message('previously unseen', minute: 2),
      _message('current', minute: 4),
    ]);
    final chat = (await db.conversationsDao.getChat(_peer))!;
    expect(chat.lastReadAt.toUtc(), _at(3));
    expect(chat.unreadCount, 1);
    expect(inbound.alerts, [(_peer, 'new'), (_peer, 'current')]);
    expect(session.outbox.replies, isEmpty);
  });

  test('sent copies advance reads without swallowing opposite-direction IDs or clearing newer messages', () async {
    await archive([
      _message('same', minute: 1),
      _message('same', minute: 2, sent: true),
      _message('newer', minute: 4),
      _message('older sent', minute: 3, sent: true),
    ]);
    final rows = await db.messagesDao.watchMessages(_peer).first;
    expect(
      rows.where((m) => m.stanzaId == 'same').map((m) => m.incoming).toSet(),
      {false, true},
    );
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    expect(inbound.alerts, [(_peer, 'newer')]);
    await xmpp.receiveMessageEvent(
      _message('sent now', sent: true, carbon: true),
    );
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
    await xmpp.receiveMessageEvent(_message('later', carbon: true));
    await xmpp.receiveMessageEvent(
      _message('sent now', sent: true, carbon: true),
    );
    await archive([_message('same', sent: true, minute: 2)]);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    expect((await db.messagesDao.watchMessages(_peer).first), hasLength(6));
    expect(inbound.alerts.last, (_peer, 'later'));
    expect(session.outbox.replies, isEmpty);
  });

  test(
    'a later sent copy removes the pending alert; history never marks read',
    () async {
      await archive([
        _message('one', minute: 1),
        _message('mine', sent: true, minute: 2),
      ]);
      expect(inbound.alerts, isEmpty);
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
      await archive([_message('two', minute: 3)]);
      xmpp.mam.page = (_, _, deliver) async {
        deliver(_message('historical', sent: true, minute: 4));
        deliver(_message('historical incoming', minute: 5));
        return const MamQueryResult(count: 2, complete: true);
      };
      await xmpp.archive.fetchHistory(JID.fromString(_peer));
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
      expect(inbound.alerts, [(_peer, 'two')]);
      expect(xmpp.receipts.map((r) => r.$2), ['one', 'two']);
    },
  );

  test('unreadable received carbon stores no fallback; wrong recipients and unreadable sent carbons are ignored', () async {
    await xmpp.receiveMessageEvent(
      _message('foreign', carbon: true, to: 'other@example.org'),
    );
    await xmpp.receiveMessageEvent(
      _message('mine', carbon: true, sent: true, error: UnknownOmemoError()),
    );
    await xmpp.receiveMessageEvent(
      _message('private fallback', carbon: true, error: UnknownOmemoError()),
    );
    expect(
      (await db.messagesDao.watchMessages(_peer).first).single.body,
      isEmpty,
    );
    expect(inbound.alerts.single.$2, isNot(contains('fallback')));
    expect(xmpp.receipts, isEmpty);
  });

  test('overlapping manual, room and account queries isolate receipts, previews and live traffic', () async {
    await session.messages.syncChat(_room, isGroup: true, mucNick: 'me');
    final started = Completer<void>();
    final finish = Completer<void>();
    DeliveryReceiptReceivedEvent confirmed(String id) =>
        DeliveryReceiptReceivedEvent(
          from: JID.fromString('$_me/pc'),
          to: JID.fromString(_peer),
          id: id,
        );
    xmpp.mam.page = (source, peer, deliver) async {
      if (peer != null) {
        deliver(_message('history', minute: 1, query: 'manual'));
        deliver(confirmed('pending'));
      } else if (source.toString() == _room) {
        deliver(_message('room', roomNick: 'Bob', minute: 1, query: 'room'));
      } else {
        deliver(confirmed('already sent'));
        deliver(_message('already sent', minute: 2));
        deliver(_message('pending', minute: 3));
        started.complete();
        await finish.future;
      }
      return const MamQueryResult(count: 1, complete: true, last: 'end');
    };
    final account = pull();
    await started.future;
    await xmpp.archive.fetchHistory(JID.fromString(_peer));
    await xmpp.catchUpRoomArchive(_room);
    expect(inbound.alerts, [(_room, 'Bob: room')]);
    await xmpp.receiveMessageEvent(_message('live'));
    expect(xmpp.receipts, [('$_peer/phone', 'live')]);
    expect(cursors, isEmpty);
    finish.complete();
    await account;
    expect(inbound.alerts, [(_room, 'Bob: room'), (_peer, 'live')]);
    expect(xmpp.receipts.last, ('$_peer/phone', 'pending'));
    expect(xmpp.receipts, hasLength(2));
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 3);
    expect((await db.conversationsDao.getChat(_room))!.unreadCount, 1);
    expect(
      inbound.messages.map((m) => m.archivePurpose),
      containsAll(ArchivePurpose.values),
    );
    expect(session.outbox.replies, ['live']);
  });

  test('partial forward failure commits only the acknowledged prefix, and retries without extra effects', () async {
    var first = true;
    var failed = false;
    xmpp.mam.page = (_, _, deliver) async {
      if (first) {
        first = false;
        deliver(_message('ok', minute: 1));
        return const MamQueryResult(count: 1, complete: false, last: 'prefix');
      }
      db.beforeUnread = () async {
        failed = true;
        throw StateError('second page failed');
      };
      deliver(_message('failed', minute: 2));
      return const MamQueryResult(
        count: 1,
        complete: true,
        last: 'uncommitted',
      );
    };
    final progress = <(String?, DateTime?)>[];
    expect(
      await xmpp.catchUpHistory(
        afterId: 'prior',
        saveCursor: (id, at) async => progress.add((id, at)),
      ),
      1,
    );
    expect(failed, isTrue);
    expect(progress, [('prefix', null)]);
    expect(inbound.alerts, [(_peer, 'ok')]);
    expect(xmpp.receipts, [('$_peer/phone', 'ok')]);
    db.beforeUnread = null;
    await archive([_message('ok', minute: 1), _message('failed', minute: 2)]);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 2);
    expect(inbound.alerts, [(_peer, 'ok'), (_peer, 'failed')]);
    expect(xmpp.receipts, [('$_peer/phone', 'ok'), ('$_peer/phone', 'failed')]);
  });

  test(
    'a newer silent history row cannot add unread when a sent copy arrives',
    () async {
      xmpp.mam.page = (_, _, deliver) async {
        deliver(_message('manual', minute: 4));
        return const MamQueryResult(count: 1, complete: true);
      };
      await xmpp.archive.fetchHistory(JID.fromString(_peer));
      await archive([_message('mine', sent: true, minute: 2)]);
      expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 0);
      expect(inbound.alerts, isEmpty);
    },
  );

  test('fin returns while DB is pending; a failed write rolls back badge and cursor, then retries once', () async {
    final entered = Completer<void>();
    final resume = Completer<void>();
    db.beforeUnread = () async {
      entered.complete();
      await resume.future;
      throw StateError('write failed');
    };
    final events = [_message('retry', minute: 1)];
    final pending = archive(events);
    await entered.future;
    expect(cursors, isEmpty);
    expect(xmpp.receipts, isEmpty);
    resume.complete();
    expect(await pending, isNull);
    expect(cursors, isEmpty);
    expect((await db.messagesDao.watchMessages(_peer).first), isEmpty);
    db.beforeUnread = null;
    await archive(events);
    await archive(events);
    expect((await db.conversationsDao.getChat(_peer))!.unreadCount, 1);
    expect(inbound.alerts, [(_peer, 'retry')]);
    expect(xmpp.receipts, [('$_peer/phone', 'retry')]);
    expect(cursors, ['end', 'end']);
  });

  test('disconnect while storing cannot commit the page cursor or flush its effects', () async {
    final entered = Completer<void>();
    final resume = Completer<void>();
    db.beforeUnread = () {
      entered.complete();
      return resume.future;
    };
    final pending = archive([_message('disconnect', minute: 1)]);
    await entered.future;
    xmpp.state = ConnectionStatus.disconnected;
    resume.complete();
    expect(await pending, isNull);
    expect(cursors, isEmpty);
    expect(inbound.alerts, isEmpty);
    expect(xmpp.receipts, isEmpty);
  });
}
