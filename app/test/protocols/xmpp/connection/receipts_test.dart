// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:xml/xml.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/connection/receipts.dart';
import 'package:resonchat/protocols/xmpp/encryption/control_policy.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';

class _Messages extends Fake implements MessageManager {
  final markers = <(String, String, String)>[];
  final chatStates = <(String, String, List<MessageProcessingHint>)>[];
  bool fail = false;

  @override
  Future<void> sendMessage(
    JID to,
    TypedMap<StanzaHandlerExtension> extensions, {
    String type = 'chat',
    bool shouldEncrypt = true,
    bool forceEncryption = false,
  }) async {
    if (fail) throw StateError('offline');
    if (extensions.get<ChatState>() case final state?) {
      chatStates.add((
        to.toString(),
        state.name,
        extensions.get<MessageProcessingHintData>()?.hints ??
            const <MessageProcessingHint>[],
      ));
      return;
    }
    markers.add((to.toString(), type, extensions.get<ChatMarkerData>()!.id));
  }
}

class _Connection extends Fake implements XmppConnection {
  final messages = _Messages();
  final sent = <Stanza>[];
  bool failSend = false;

  @override
  T? getManagerById<T extends XmppManagerBase>(String id) =>
      id == messageManager ? messages as T : null;

  @override
  Future<XMLNode?> sendStanza(StanzaDetails details) async {
    if (failSend) throw StateError('offline');
    sent.add(details.stanza);
    return null;
  }
}

pqo.Omemo2EncryptedMessage _payload() => pqo.Omemo2EncryptedMessage(
  sid: 1,
  keysByJid: {
    'alice@example.org': [
      pqo.Omemo2Key(rid: 2, data: utf8.encode('wrap'), kex: false),
    ],
  },
  payload: utf8.encode('ciphertext'),
  commit: Uint8List(64)..fillRange(0, 64, 1),
);

typedef _PqCall = ({
  List<String> recipients,
  String to,
  String? body,
  List<XmlElement> content,
  bool acceptEmpty,
});

class _Pq extends Fake implements PqOmemoManager {
  final calls = <_PqCall>[];
  bool blocked = false;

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
    return PqSendResult.sent(_payload());
  }
}

class _Service extends XmppService {
  _Service({PqOmemoManager? pq, AccountDatabase? db})
    : super(pqOmemo: pq, accountDb: db) {
    if (db != null) inboundSink = _Sink();
  }

  @override
  final _Connection connection = _Connection();
  @override
  ConnectionStatus state = ConnectionStatus.connected;
  @override
  String get myJid => 'me@example.org';

  @override
  Future<List<String>> encryptionMembers(String room) async => const [
    'alice@example.org',
  ];
}

class _Sink extends Fake implements XmppInboundSink {
  @override
  Future<bool> storeMessage(
    InboundMessage message,
    ArchiveBatch? batch,
  ) async => true;

  @override
  Future<void> storeDelivery(DeliveryReceipt receipt) async {}

  @override
  Future<void> storeRead(ReadReceipt receipt) async {}
}

void main() {
  final peer = JID.fromString('alice@example.org');
  final room = JID.fromString('room@example.org');

  test(
    'live receipts ignore transport failure and stop after disconnect',
    () async {
      final service = _Service();
      final connection = service.connection..failSend = true;
      await service.sendDeliveryReceipt(peer, '1');
      service.state = ConnectionStatus.disconnected;
      await service.sendDeliveryReceipt(peer, '2');
      service.state = ConnectionStatus.connected;
      service.sendDeliveryReceipts = false;
      await service.sendDeliveryReceipt(peer, '3');
      expect(connection.sent, isEmpty);
      service.sendDeliveryReceipts = true;
      connection.failSend = false;
      await service.sendDeliveryReceipt(peer, '4');
      expect(
        connection.sent.single.firstTag('received')?.attributes['id'],
        '4',
      );
    },
  );

  test(
    'receipt namespaces share one stored stanza and stay plaintext',
    () async {
      final service = _Service();
      await service.sendDeliveryReceipt(
        peer,
        '7',
        namespaces: const [deliveryXmlns, chatMarkersXmlns],
      );
      final stanza = service.connection.sent.single;
      expect(stanza.to, peer.toString());
      expect(stanza.type, 'chat');
      expect(
        [
          for (final node in stanza.findTags('received'))
            (node.xmlns, node.attributes['id']),
        ],
        [(deliveryXmlns, '7'), (chatMarkersXmlns, '7')],
      );
      expect(stanza.firstTag('store'), isNotNull);
      expect(stanza.firstTag('encrypted'), isNull);
    },
  );

  test('archive replies suppress duplicate requests in either order and only for that sender', () {
    final phone = JID.fromString('alice@example.org/phone');
    final bob = JID.fromString('bob@example.org');
    final receipts = CatchUpReceipts()
      ..request(phone, '1')
      ..confirm(peer, '1')
      ..confirm(peer, '2')
      ..request(phone, '2')
      ..request(bob, '1')
      ..request(phone, '3')
      ..request(peer, '3');
    expect(receipts.takePending(), [(to: bob, id: '1'), (to: phone, id: '3')]);
    expect(receipts.takePending(), isEmpty);
  });

  test(
    'PQ delivery receipts carry the received elements only inside the envelope',
    () async {
      final pq = _Pq();
      final service = _Service(pq: pq);
      await service.sendDeliveryReceipt(
        peer,
        '9',
        namespaces: const [deliveryXmlns, chatMarkersXmlns],
        transport: ControlEventTransport.pqOmemo,
      );
      final call = pq.calls.single;
      expect(call.to, 'alice@example.org');
      expect(call.recipients, ['alice@example.org']);
      expect(call.body, isNull);
      final content = call.content.map((e) => e.toXmlString()).join();
      expect(content, contains('<received'));
      expect(content, contains(deliveryXmlns));
      expect(content, contains(chatMarkersXmlns));
      expect(content, contains("id='9'"));

      final stanza = service.connection.sent.single;
      expect(stanza.to, peer.toString());
      expect(stanza.type, 'chat');
      expect(stanza.firstTag('received'), isNull);
      expect(stanza.firstTag('store'), isNotNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.toXml(), contains(pqo.omemo2Xmlns));
      expect(stanza.toXml(), contains('urn:xmpp:eme:0'));
      expect(service.connection.messages.markers, isEmpty);
    },
  );

  test(
    'concurrent and repeated reads share a marker only within a chat',
    () async {
      final service = _Service();
      await Future.wait([
        service.sendDisplayedMarker(
          peer,
          '1',
          transport: ControlEventTransport.plaintext,
        ),
        service.sendDisplayedMarker(
          JID.fromString(peer.toString()),
          '1',
          transport: ControlEventTransport.plaintext,
        ),
      ]);
      await service.sendDisplayedMarker(
        peer,
        '1',
        transport: ControlEventTransport.plaintext,
      );
      await service.sendDisplayedMarker(
        peer,
        '2',
        transport: ControlEventTransport.plaintext,
      );
      await service.sendDisplayedMarker(
        JID.fromString('room@example.org'),
        '2',
        groupchat: true,
        transport: ControlEventTransport.plaintext,
      );
      expect(service.connection.messages.markers, [
        ('alice@example.org', 'chat', '1'),
        ('alice@example.org', 'chat', '2'),
        ('room@example.org', 'groupchat', '2'),
      ]);
    },
  );

  test(
    'offline, disabled and failed markers remain eligible for retry',
    () async {
      final service = _Service()..state = ConnectionStatus.disconnected;
      final messages = service.connection.messages;
      await service.sendDisplayedMarker(
        peer,
        '1',
        transport: ControlEventTransport.plaintext,
      );
      service
        ..state = ConnectionStatus.connected
        ..sendReadReceipts = false;
      await service.sendDisplayedMarker(
        peer,
        '1',
        transport: ControlEventTransport.plaintext,
      );
      expect(messages.markers, isEmpty);
      service.sendReadReceipts = true;
      messages.fail = true;
      await expectLater(
        service.sendDisplayedMarker(
          peer,
          '1',
          transport: ControlEventTransport.plaintext,
        ),
        throwsStateError,
      );
      messages.fail = false;
      await service.sendDisplayedMarker(
        peer,
        '1',
        transport: ControlEventTransport.plaintext,
      );
      expect(messages.markers, hasLength(1));
    },
  );

  test(
    'a blocked marker is not sent and does not poison the next one',
    () async {
      final service = _Service();
      await service.sendDisplayedMarker(
        room,
        '1',
        groupchat: true,
        transport: ControlEventTransport.blocked,
      );
      expect(service.connection.messages.markers, isEmpty);
      await service.sendDisplayedMarker(
        room,
        '1',
        groupchat: true,
        transport: ControlEventTransport.plaintext,
      );
      expect(service.connection.messages.markers, [
        ('room@example.org', 'groupchat', '1'),
      ]);
      await service.sendDisplayedMarker(
        room,
        '2',
        groupchat: true,
        transport: ControlEventTransport.blocked,
      );
      expect(service.connection.messages.markers, hasLength(1));
    },
  );

  test(
    'PQ displayed markers are encrypted and never fall back to plaintext',
    () async {
      final pq = _Pq();
      final service = _Service(pq: pq);
      await service.sendDisplayedMarker(
        peer,
        'm1',
        transport: ControlEventTransport.pqOmemo,
      );
      await service.sendDisplayedMarker(
        peer,
        'm1',
        transport: ControlEventTransport.pqOmemo,
      );
      expect(pq.calls, hasLength(1));
      final call = pq.calls.single;
      expect(call.to, 'alice@example.org');
      expect(call.body, isNull);
      final content = call.content.map((e) => e.toXmlString()).join();
      expect(content, contains('displayed'));
      expect(content, contains(chatMarkersXmlns));
      expect(content, contains("id='m1'"));

      final stanza = service.connection.sent.single;
      expect(stanza.to, peer.toString());
      expect(stanza.type, 'chat');
      expect(stanza.firstTag('displayed'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.firstTag('store'), isNotNull);
      expect(service.connection.messages.markers, isEmpty);

      pq.blocked = true;
      await service.sendDisplayedMarker(
        peer,
        'm2',
        transport: ControlEventTransport.pqOmemo,
      );
      expect(service.connection.sent, hasLength(1));
      expect(service.connection.messages.markers, isEmpty);
      pq.blocked = false;
      await service.sendDisplayedMarker(
        peer,
        'm2',
        transport: ControlEventTransport.pqOmemo,
      );
      expect(service.connection.sent, hasLength(2));
    },
  );

  test(
    'PQ group displayed markers route to the room and key to its members',
    () async {
      final pq = _Pq();
      final service = _Service(pq: pq);
      await service.sendDisplayedMarker(
        room,
        'room-m1',
        groupchat: true,
        transport: ControlEventTransport.pqOmemo,
      );
      final call = pq.calls.single;
      expect(call.to, 'room@example.org');
      expect(call.recipients, ['alice@example.org']);
      final stanza = service.connection.sent.single;
      expect(stanza.to, 'room@example.org');
      expect(stanza.type, 'groupchat');
      expect(stanza.firstTag('displayed'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(service.connection.messages.markers, isEmpty);
    },
  );

  Future<({_Service service, _Pq pq, AccountDatabase db})> dispatchService({
    required bool trusted,
    required Track track,
  }) async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    final db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.conversationsDao.upsertChat(peer.toString());
    if (trusted) {
      await db.metadataDao.setMetaValue('trusted:${peer.toString()}', '1');
    }
    if (track != Track.omemo) {
      await db.conversationsDao.setTrackOverride(peer.toString(), track);
    }
    final pq = _Pq();
    return (service: _Service(pq: pq, db: db), pq: pq, db: db);
  }

  MessageEvent incomingEvent({
    String id = 'in1',
    bool request = true,
    bool markable = false,
  }) => MessageEvent(
    JID.fromString('${peer.toString()}/phone'),
    JID.fromString('me@example.org/pc'),
    false,
    TypedMap<StanzaHandlerExtension>.fromList([
      MessageBodyData('hello'),
      if (request) const MessageDeliveryReceiptData(true),
      if (markable) const MarkableData(true),
    ]),
    id: id,
    type: 'chat',
  );

  List<String?> receivedNamespaces(Stanza stanza) => [
    for (final node in stanza.findTags('received')) node.xmlns,
  ];

  test('trusted plaintext markable receipts carry both namespaces', () async {
    final env = await dispatchService(trusted: true, track: Track.none);
    await env.service.receiveMessageEvent(
      incomingEvent(request: true, markable: true),
    );
    await pumpEventQueue();
    final stanza = env.service.connection.sent.single;
    expect(receivedNamespaces(stanza), [deliveryXmlns, chatMarkersXmlns]);
    expect(stanza.firstTag('encrypted'), isNull);
    expect(stanza.firstTag('store'), isNotNull);
  });

  test(
    'untrusted plaintext keeps the legacy receipt but adds no markable reply',
    () async {
      final env = await dispatchService(trusted: false, track: Track.omemo);
      await env.service.receiveMessageEvent(
        incomingEvent(request: true, markable: true),
      );
      await pumpEventQueue();
      expect(receivedNamespaces(env.service.connection.sent.single), [
        deliveryXmlns,
      ]);
      expect(env.pq.calls, isEmpty);
    },
  );

  test('an untrusted markable-only message gets no receipt', () async {
    final env = await dispatchService(trusted: false, track: Track.none);
    await env.service.receiveMessageEvent(
      incomingEvent(request: false, markable: true),
    );
    await pumpEventQueue();
    expect(env.service.connection.sent, isEmpty);
    expect(env.pq.calls, isEmpty);
  });

  test(
    'trusted PQ markable receipts are encrypted with both namespaces',
    () async {
      final env = await dispatchService(trusted: true, track: Track.pqOmemo);
      await env.service.receiveMessageEvent(
        incomingEvent(request: true, markable: true),
      );
      await pumpEventQueue();
      final call = env.pq.calls.single;
      expect(call.body, isNull);
      final content = call.content.map((e) => e.toXmlString()).join();
      expect(content, contains(deliveryXmlns));
      expect(content, contains(chatMarkersXmlns));
      final stanza = env.service.connection.sent.single;
      expect(stanza.firstTag('received'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.firstTag('store'), isNotNull);
    },
  );

  test(
    'untrusted PQ messages get no receipt and no plaintext fallback',
    () async {
      final env = await dispatchService(trusted: false, track: Track.pqOmemo);
      await env.service.receiveMessageEvent(
        incomingEvent(request: true, markable: true),
      );
      await pumpEventQueue();
      expect(env.service.connection.sent, isEmpty);
      expect(env.pq.calls, isEmpty);
    },
  );

  test(
    '1:1 typing keeps its plaintext no-store stanza on non-PQ tracks',
    () async {
      final service = _Service();
      await service.sendChatState(peer, TypingState.composing);
      expect(service.connection.sent, isEmpty);
      final state = service.connection.messages.chatStates.single;
      expect(state.$1, peer.toString());
      expect(state.$2, 'composing');
      expect(state.$3, [MessageProcessingHint.noStore]);
    },
  );

  test(
    'PQ 1:1 typing is encrypted with no body and no plaintext copy',
    () async {
      final env = await dispatchService(trusted: true, track: Track.pqOmemo);
      await env.service.sendChatState(peer, TypingState.paused);
      final call = env.pq.calls.single;
      expect(call.to, 'alice@example.org');
      expect(call.body, isNull);
      final content = call.content.map((e) => e.toXmlString()).join();
      expect(content, contains('paused'));
      expect(content, contains(chatStateXmlns));
      final stanza = env.service.connection.sent.single;
      expect(stanza.to, peer.toString());
      expect(stanza.type, 'chat');
      expect(stanza.firstTag('paused'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.firstTag('no-store'), isNotNull);
      expect(stanza.firstTag('store'), isNull);
      expect(env.service.connection.messages.chatStates, isEmpty);
    },
  );

  test('blocked PQ typing sends nothing and does not fall back', () async {
    final env = await dispatchService(trusted: true, track: Track.pqOmemo);
    env.pq.blocked = true;
    await env.service.sendChatState(peer, TypingState.composing);
    expect(env.service.connection.sent, isEmpty);
    expect(env.service.connection.messages.chatStates, isEmpty);
  });

  test(
    'PQ 1:1 reactions carry the reaction and thread only inside the envelope',
    () async {
      final env = await dispatchService(trusted: true, track: Track.pqOmemo);
      expect(
        await env.service.setReactions(
          peer,
          isGroup: false,
          targetId: 'origin-1',
          targetEncMode: EncModeToken.forOutgoing(Track.pqOmemo).wire,
          emojis: const ['👍'],
          threadId: 'thread-1',
          threadParent: 'parent-1',
        ),
        isTrue,
      );
      final call = env.pq.calls.single;
      expect(call.body, isNull);
      final content = call.content.map((e) => e.toXmlString()).join();
      expect(content, contains('reactions'));
      expect(content, contains("id='origin-1'"));
      expect(content, contains('👍'));
      expect(content, contains('thread-1'));
      expect(content, contains('parent-1'));
      final stanza = env.service.connection.sent.single;
      expect(stanza.firstTag('reactions'), isNull);
      expect(stanza.firstTag('encrypted'), isNotNull);
      expect(stanza.firstTag('store'), isNotNull);
    },
  );

  test(
    'blocked PQ reaction returns false without plaintext fallback',
    () async {
      final env = await dispatchService(trusted: true, track: Track.pqOmemo);
      env.pq.blocked = true;
      expect(
        await env.service.setReactions(
          peer,
          isGroup: false,
          targetId: 'm1',
          targetEncMode: EncModeToken.forOutgoing(Track.pqOmemo).wire,
          emojis: const ['👍'],
        ),
        isFalse,
      );
      expect(env.service.connection.sent, isEmpty);
    },
  );

  test('plaintext reaction keeps the existing cleartext stanza', () async {
    final env = await dispatchService(trusted: true, track: Track.none);
    expect(
      await env.service.setReactions(
        peer,
        isGroup: false,
        targetId: 'm1',
        targetEncMode: Track.none.stored,
        emojis: const ['👍'],
      ),
      isTrue,
    );
    final stanza = env.service.connection.sent.single;
    expect(stanza.firstTag('reactions'), isNotNull);
    expect(stanza.firstTag('encrypted'), isNull);
    expect(env.pq.calls, isEmpty);
  });

  test(
    'protected or unknown group reactions never fall back to plaintext',
    () async {
      final env = await dispatchService(trusted: true, track: Track.pqOmemo);
      await env.db.conversationsDao.upsertChat(
        room.toString(),
        isGroup: true,
        mucPrivateNonAnonymous: true,
      );
      for (final track in [Track.pqOmemo, Track.omemo]) {
        await env.db.conversationsDao.setTrackOverride(room.toString(), track);
        expect(
          await env.service.setReactions(
            room,
            isGroup: true,
            targetId: 'room-stanza',
            targetEncMode: Track.none.stored,
            emojis: const ['👍'],
          ),
          isFalse,
          reason: '${track.name} group must not send a plaintext reaction',
        );
      }
      // A missing chat row leaves the policy unknown.
      expect(
        await env.service.setReactions(
          JID.fromString('unknown-room@example.org'),
          isGroup: true,
          targetId: 'room-stanza',
          targetEncMode: Track.none.stored,
          emojis: const ['👍'],
        ),
        isFalse,
      );
      // A stored policy that cannot be parsed is unknown as well.
      await env.db.customStatement(
        "UPDATE chats SET track_override='mystery' WHERE jid=?",
        [room.toString()],
      );
      expect(
        await env.service.setReactions(
          room,
          isGroup: true,
          targetId: 'room-stanza',
          targetEncMode: Track.none.stored,
          emojis: const ['👍'],
        ),
        isFalse,
      );
      // An explicit plaintext group still cannot react in the clear to a
      // target whose own protection is protected or unknown.
      await env.db.conversationsDao.setTrackOverride(
        room.toString(),
        Track.none,
      );
      for (final target in [
        EncModeToken.forOutgoing(Track.pqOmemo).wire,
        'mystery',
        '',
      ]) {
        expect(
          await env.service.setReactions(
            room,
            isGroup: true,
            targetId: 'room-stanza',
            targetEncMode: target,
            emojis: const ['👍'],
          ),
          isFalse,
        );
      }
      expect(env.service.connection.sent, isEmpty);
      expect(env.pq.calls, isEmpty);
    },
  );

  test('explicit plaintext group reactions keep the legacy path', () async {
    final env = await dispatchService(trusted: true, track: Track.none);
    await env.db.conversationsDao.upsertChat(
      room.toString(),
      isGroup: true,
      mucPrivateNonAnonymous: true,
    );
    await env.db.conversationsDao.setTrackOverride(room.toString(), Track.none);
    expect(
      await env.service.setReactions(
        room,
        isGroup: true,
        targetId: 'room-stanza',
        targetEncMode: Track.none.stored,
        emojis: const ['👍'],
      ),
      isTrue,
    );
    final stanza = env.service.connection.sent.single;
    expect(stanza.firstTag('reactions'), isNotNull);
    expect(stanza.firstTag('encrypted'), isNull);
    expect(env.pq.calls, isEmpty);
  });
}
