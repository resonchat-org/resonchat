// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class _Service extends XmppService {
  final failures = StreamController<DeliveryFailure>();
  @override
  Stream<DeliveryFailure> get deliveryFailures => failures.stream;
  @override
  Future<void> disconnect() => failures.close();
}

void main() {
  test('a session records bounces while no conversation is open', () async {
    final xmpp = _Service();
    final db = AccountDatabase(NativeDatabase.memory());
    final protocol = XmppProtocol(wakeScheduler: NoopWakeScheduler());
    addTearDown(protocol.dispose);
    final session = XmppSession(
      owner: protocol,
      visibility: ConversationVisibility(),
      account: const StoredAccount(
        id: 'a',
        config: XmppConfig('me@example.org', '', null),
      ),
      db: db,
      xmpp: xmpp,
    );
    addTearDown(db.close);
    addTearDown(session.dispose);
    const chat = 'peer@example.org';
    await db.conversationsDao.upsertChat(chat);
    await db.messagesDao.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: chat,
        sender: 'me',
        body: 'test',
        incoming: false,
        stanzaId: const Value('sent'),
        sendStatus: const Value(MessageSendStatus.send),
      ),
    );
    final stored = db.messagesDao
        .watchMessages(chat)
        .firstWhere(
          (rows) => rows.single.sendStatus == MessageSendStatus.sendFailed,
        );
    xmpp.failures.add(
      DeliveryFailure(
        stanzaId: 'sent',
        from: JID.fromString('$chat/phone'),
        reason: 'offline',
      ),
    );
    expect((await stored).single.deliveryError, 'offline');
  });

  group('describeStanzaError keeps the server\'s reason', () {
    test('a generic condition keeps type, condition and text', () {
      expect(
        describeStanzaError(
          GenericStanzaError(
            type: 'auth',
            code: '',
            text: 'Access denied by service policy',
            condition: 'forbidden',
          ),
        ),
        'auth/forbidden: Access denied by service policy',
      );
    });

    test('a condition without text still names itself', () {
      expect(
        describeStanzaError(
          GenericStanzaError(
            type: 'cancel',
            code: '404',
            text: '',
            condition: 'item-not-found',
          ),
        ),
        'cancel/item-not-found',
      );
    });

    test('a modelled error falls back to its own rendering', () {
      expect(describeStanzaError(ServiceUnavailableError()), isNotEmpty);
    });
  });

  group('delivery failure is recorded against the right message', () {
    late AccountDatabase db;
    const peer = 'peer@example.org';
    const other = 'other@example.org';
    setUp(() => db = AccountDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> seed(
      String chat,
      String id, {
      bool incoming = false,
      int status = MessageSendStatus.waiting,
      int second = 0,
    }) async {
      await db.conversationsDao.upsertChat(chat);
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: chat,
          sender: incoming ? chat : 'me',
          body: id,
          stanzaId: Value(id),
          timestamp: Value(DateTime.utc(2026).add(Duration(seconds: second))),
          incoming: incoming,
          sendStatus: Value(status),
        ),
      );
    }

    test('a refusal belongs only to the matching outgoing message', () async {
      await seed(peer, 'same');
      await seed(other, 'same');
      await seed(
        peer,
        'incoming',
        incoming: true,
        status: MessageSendStatus.received,
      );
      expect(
        await db.messagesDao.markDeliveryFailure(peer, 'same', 'forbidden'),
        isTrue,
      );
      for (final id in ['incoming', 'missing', '']) {
        expect(
          await db.messagesDao.markDeliveryFailure(peer, id, 'forbidden'),
          isFalse,
          reason: id,
        );
      }
      final row = (await db.messagesDao.messageWithStanzaId(peer, 'same'))!;
      expect(row.deliveryError, 'forbidden');
      expect(row.sendStatus, MessageSendStatus.sendFailed);
      expect(
        (await db.messagesDao.messageWithStanzaId(
          other,
          'same',
        ))!.deliveryError,
        isEmpty,
      );
    });

    test(
      'socket completion cannot erase an earlier receipt or bounce',
      () async {
        await seed(peer, 'sent');
        await seed(peer, 'failed');
        await db.messagesDao.markDelivered(peer, 'sent');
        await db.messagesDao.markDeliveryFailure(peer, 'failed', 'offline');
        for (final id in ['sent', 'failed']) {
          await db.messagesDao.updateSendStatus(
            peer,
            id,
            MessageSendStatus.send,
          );
        }
        expect(
          (await db.messagesDao.messageWithStanzaId(peer, 'sent'))!.sendStatus,
          MessageSendStatus.sendReceived,
        );
        expect(
          (await db.messagesDao.messageWithStanzaId(
            peer,
            'failed',
          ))!.deliveryError,
          'offline',
        );
      },
    );

    test('a late failure cannot undo a read or delivery receipt', () async {
      for (final status in [
        MessageSendStatus.sendReceived,
        MessageSendStatus.sendDisplayed,
      ]) {
        await seed(peer, '$status', status: status);
        expect(
          await db.messagesDao.markDeliveryFailure(peer, '$status', 'late'),
          isFalse,
        );
      }
    });

    test('a marker does not infer ordering within a stored second', () async {
      for (final id in ['one', 'two', 'three']) {
        await seed(peer, id, status: MessageSendStatus.sendReceived);
      }
      await db.messagesDao.markDisplayed(peer, 'two');
      expect(
        (await db.messagesDao.messageWithStanzaId(peer, 'one'))!.sendStatus,
        MessageSendStatus.sendReceived,
      );
      expect(
        (await db.messagesDao.messageWithStanzaId(peer, 'two'))!.sendStatus,
        MessageSendStatus.sendDisplayed,
      );
      expect(
        (await db.messagesDao.messageWithStanzaId(peer, 'three'))!.sendStatus,
        MessageSendStatus.sendReceived,
      );
    });

    for (final barrier in [
      MessageSendStatus.send,
      MessageSendStatus.received,
      MessageSendStatus.waiting,
      MessageSendStatus.sendFailed,
    ]) {
      test(
        'displayed stops at the first non-delivered row ($barrier)',
        () async {
          await seed(peer, 'old', status: MessageSendStatus.sendReceived);
          await seed(
            peer,
            'gap',
            second: 1,
            status: barrier,
            incoming: barrier == MessageSendStatus.received,
          );
          await seed(
            peer,
            'delivered',
            second: 2,
            status: MessageSendStatus.sendReceived,
          );
          await seed(peer, 'target', second: 3, status: MessageSendStatus.send);
          expect(await db.messagesDao.markDisplayed(peer, 'target'), 2);
          expect(
            (await db.messagesDao.watchMessages(peer).first).map(
              (m) => m.sendStatus,
            ),
            [
              MessageSendStatus.sendReceived,
              barrier,
              MessageSendStatus.sendDisplayed,
              MessageSendStatus.sendDisplayed,
            ],
          );
        },
      );
    }
  });

  group('only a content stanza can fail delivery', () {
    MessageEvent bounce({String? body, bool encrypted = false}) => MessageEvent(
      JID.fromString('peer@example.org'),
      JID.fromString('me@example.org'),
      encrypted,
      TypedMap<StanzaHandlerExtension>.fromList([
        if (body != null) MessageBodyData(body),
      ]),
      id: 'm1',
      type: 'error',
    );

    test('a body counts', () {
      expect(carriesMessageContent(bounce(body: 'hello')), isTrue);
    });

    test('an encrypted stanza counts', () {
      expect(carriesMessageContent(bounce(encrypted: true)), isTrue);
    });

    test('a bounced chat state does not', () {
      // Servers echo <composing/> back with the peer as `from` and an
      // <error/>; treating that as a message failure is what invented the
      // "not a mutual subscription" dialog for an offline contact.
      expect(carriesMessageContent(bounce()), isFalse);
    });
  });

  group('a cancelled send says why nothing went out', () {
    test('no usable device is named', () {
      expect(
        describeSendingCancellation(OmemoNotSupportedForContactException()),
        contains('no usable encryption device'),
      );
    });

    test('other encryption failures stay generic', () {
      expect(
        describeSendingCancellation(UnknownOmemoError()),
        contains('could not be encrypted'),
      );
      expect(describeSendingCancellation(null), startsWith('cancel'));
    });
  });
}
