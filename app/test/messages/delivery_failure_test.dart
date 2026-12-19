// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//

import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';

// A message the server refused must not look sent.
//
// Discovered by measurement: conversations.im answers every stanza outside a
// mutual subscription with
//
//   <error type='auth'><forbidden/>
//   <text>Access denied by service policy</text></error>
//
// which used to be indistinguishable from a delivered message. These tests
// pin the two halves: the failure is recorded against the right stanza, and
// the contact state is described honestly.

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/protocols/xmpp/config.dart';

import 'dart:async';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';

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
    final db = AppDatabase(NativeDatabase.memory());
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
    await db.upsertChat(chat);
    await db.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: chat,
        sender: 'me',
        body: 'test',
        incoming: false,
        stanzaId: const Value('sent'),
        sendStatus: const Value(MessageSendStatus.send),
      ),
    );
    final stored = db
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
    late AppDatabase db;
    const peer = 'peer@example.org';
    const other = 'other@example.org';
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> seed(
      String chat,
      String id, {
      bool incoming = false,
      int status = MessageSendStatus.waiting,
    }) async {
      await db.upsertChat(chat);
      await db.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: chat,
          sender: incoming ? chat : 'me',
          body: id,
          stanzaId: Value(id),
          timestamp: Value(DateTime.utc(2026)),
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
      expect(await db.markDeliveryFailure(peer, 'same', 'forbidden'), isTrue);
      for (final id in ['incoming', 'missing', '']) {
        expect(
          await db.markDeliveryFailure(peer, id, 'forbidden'),
          isFalse,
          reason: id,
        );
      }
      final row = (await db.messageWithStanzaId(peer, 'same'))!;
      expect(row.deliveryError, 'forbidden');
      expect(row.sendStatus, MessageSendStatus.sendFailed);
      expect(
        (await db.messageWithStanzaId(other, 'same'))!.deliveryError,
        isEmpty,
      );
    });

    test(
      'socket completion cannot erase an earlier receipt or bounce',
      () async {
        await seed(peer, 'sent');
        await seed(peer, 'failed');
        await db.markDelivered(peer, 'sent');
        await db.markDeliveryFailure(peer, 'failed', 'offline');
        for (final id in ['sent', 'failed']) {
          await db.updateSendStatus(peer, id, MessageSendStatus.send);
        }
        expect(
          (await db.messageWithStanzaId(peer, 'sent'))!.sendStatus,
          MessageSendStatus.sendReceived,
        );
        expect(
          (await db.messageWithStanzaId(peer, 'failed'))!.deliveryError,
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
        expect(await db.markDeliveryFailure(peer, '$status', 'late'), isFalse);
      }
    });

    test(
      'a marker excludes messages sent later in the same stored second',
      () async {
        for (final id in ['one', 'two', 'three']) {
          await seed(peer, id, status: MessageSendStatus.send);
        }
        await db.markDisplayed(peer, 'two');
        expect(
          (await db.messageWithStanzaId(peer, 'one'))!.sendStatus,
          MessageSendStatus.sendDisplayed,
        );
        expect(
          (await db.messageWithStanzaId(peer, 'two'))!.sendStatus,
          MessageSendStatus.sendDisplayed,
        );
        expect(
          (await db.messageWithStanzaId(peer, 'three'))!.sendStatus,
          MessageSendStatus.send,
        );
      },
    );
  });

  group('contact state is described honestly', () {
    test('only "both" counts as mutual', () {
      expect(
        const ContactState(subscription: 'both', asked: false).isMutual,
        isTrue,
      );
      for (final s in ['none', 'to', 'from']) {
        expect(
          ContactState(subscription: s, asked: false).isMutual,
          isFalse,
          reason: '$s is not mutual',
        );
      }
    });

    test('a pending request is stated as pending, not as a failure', () {
      expect(
        const ContactState(subscription: 'from', asked: true).summary,
        contains('pending'),
      );
      // RFC 6121: `from` means they are subscribed to us, so they see us.
      expect(
        const ContactState(subscription: 'from', asked: false).summary,
        contains('you cannot see them'),
      );
      // `to` means we are subscribed to them, so we see them.
      expect(
        const ContactState(subscription: 'to', asked: false).summary,
        contains('they cannot see you'),
      );
      expect(
        const ContactState(subscription: 'none', asked: false).summary,
        'not a contact',
      );
    });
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
