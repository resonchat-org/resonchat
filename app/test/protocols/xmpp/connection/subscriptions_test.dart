// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

class _Presence extends Fake implements PresenceManager {
  final sent = <String>[];
  Future<void> Function()? onRequest;
  @override
  Future<void> requestSubscription(JID to) async {
    sent.add('subscribe $to');
    await onRequest?.call();
  }

  @override
  Future<void> unsubscribe(JID to) async => sent.add('unsubscribe $to');
  @override
  Future<void> acceptSubscriptionRequest(JID to) async =>
      sent.add('subscribed $to');
  @override
  Future<void> rejectSubscriptionRequest(JID to) async =>
      sent.add('unsubscribed $to');
}

class _Connection extends Fake implements XmppConnection {
  final manager = _Presence();
  @override
  T? getManagerById<T extends XmppManagerBase>(String id) =>
      id == presenceManager ? manager as T : null;
}

class _Service extends XmppService {
  _Service(AccountDatabase db) : super(accountDb: db);
  @override
  final _Connection connection = _Connection();
  @override
  ConnectionStatus state = ConnectionStatus.connected;
}

void main() {
  const bare = 'alice@example.org';
  final peer = JID.fromString('$bare/phone');
  late _Service service;
  late AccountDatabase db;
  setUp(() {
    db = AccountDatabase(NativeDatabase.memory());
    service = _Service(db);
  });
  tearDown(() => db.close());
  for (final change in SubscriptionChange.values) {
    test('$change clears only the corresponding direction', () async {
      await service.receiveSubscriptionRequest(peer);
      expect(await service.requestSubscription(peer), isTrue);
      expect(await service.requestSubscription(peer), isFalse);
      await service.applySubscriptionChange(
        SubscriptionChangedEvent(from: peer, change: change),
      );
      final remaining =
          (await db.contactsDao.watchSubscriptionRequests().first).single;
      final withdrew = change == SubscriptionChange.unsubscribe;
      expect(remaining.jid, bare);
      expect(remaining.outgoing, withdrew);
      expect(service.pendingIncomingRequests.contains(bare), !withdrew);
      expect(service.pendingOutgoingRequests.contains(bare), withdrew);
    });
  }
  test('an immediate answer cannot recreate a pending row', () async {
    service.connection.manager.onRequest = () =>
        service.applySubscriptionChange(
          SubscriptionChangedEvent(
            from: peer,
            change: SubscriptionChange.subscribed,
          ),
        );
    expect(await service.requestSubscription(peer), isTrue);
    expect(await db.contactsDao.watchSubscriptionRequests().first, isEmpty);
    expect(service.pendingOutgoingRequests, isEmpty);
  });
  test(
    'send cancel to bare JID and keep both requests on offline failure',
    () async {
      await service.requestSubscription(peer);
      await service.receiveSubscriptionRequest(peer);
      service.state = ConnectionStatus.disconnected;
      await expectLater(service.cancelSubscription(peer), throwsStateError);
      await expectLater(service.acceptSubscription(peer), throwsStateError);
      await expectLater(service.rejectSubscription(peer), throwsStateError);
      expect(service.pendingOutgoingRequests, {bare});
      expect(service.pendingIncomingRequests, {bare});
      expect(
        await db.contactsDao.watchSubscriptionRequests().first,
        hasLength(2),
      );
      service.state = ConnectionStatus.connected;
      await service.cancelSubscription(peer);
      expect(
        (await db.contactsDao.watchSubscriptionRequests().first)
            .single
            .outgoing,
        isFalse,
      );
      await service.acceptSubscription(peer);
      expect(await db.contactsDao.watchSubscriptionRequests().first, isEmpty);
      expect(service.pendingOutgoingRequests, isEmpty);
      expect(service.pendingIncomingRequests, isEmpty);
      expect(service.connection.manager.sent, [
        'subscribe $bare',
        'unsubscribe $bare',
        'subscribed $bare',
      ]);
    },
  );
}
