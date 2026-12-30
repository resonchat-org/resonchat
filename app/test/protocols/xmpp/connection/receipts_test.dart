// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/connection/receipts.dart';

class _Messages extends Fake implements MessageManager {
  final markers = <(String, String, String)>[];
  bool fail = false;
  final receipts = <String>[];

  @override
  Future<void> sendMessage(
    JID to,
    TypedMap<StanzaHandlerExtension> extensions, {
    String type = 'chat',
    bool shouldEncrypt = true,
    bool forceEncryption = false,
  }) async {
    if (extensions.get<MessageDeliveryReceivedData>() case final receipt?) {
      receipts.add(receipt.id);
      if (fail) throw StateError('offline');
      return;
    }
    if (fail) throw StateError('offline');
    markers.add((to.toString(), type, extensions.get<ChatMarkerData>()!.id));
  }
}

class _Connection extends Fake implements XmppConnection {
  final messages = _Messages();
  @override
  T? getManagerById<T extends XmppManagerBase>(String id) =>
      id == messageManager ? messages as T : null;
}

class _Service extends XmppService {
  @override
  final _Connection connection = _Connection();
  @override
  ConnectionStatus state = ConnectionStatus.connected;
}

void main() {
  final peer = JID.fromString('alice@example.org');
  test(
    'live receipts ignore transport failure and stop after disconnect',
    () async {
      final service = _Service();
      final messages = service.connection.messages..fail = true;
      await service.sendDeliveryReceipt(peer, '1');
      service.state = ConnectionStatus.disconnected;
      await service.sendDeliveryReceipt(peer, '2');
      service.state = ConnectionStatus.connected;
      service.sendDeliveryReceipts = false;
      await service.sendDeliveryReceipt(peer, '3');
      expect(messages.receipts, ['1']);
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
    'concurrent and repeated reads share a marker only within a chat',
    () async {
      final service = _Service();
      await Future.wait([
        service.sendDisplayedMarker(peer, '1'),
        service.sendDisplayedMarker(JID.fromString(peer.toString()), '1'),
      ]);
      await service.sendDisplayedMarker(peer, '1');
      await service.sendDisplayedMarker(peer, '2');
      await service.sendDisplayedMarker(
        JID.fromString('room@example.org'),
        '2',
        groupchat: true,
      );
      expect(service.connection.messages.markers, [
        ('alice@example.org', 'chat', '1'),
        ('alice@example.org', 'chat', '2'),
        ('room@example.org', 'groupchat', '2'),
      ]);
    },
  );

  test(
    'offline, disabled and failed receipts remain eligible for retry',
    () async {
      final service = _Service()..state = ConnectionStatus.disconnected;
      final messages = service.connection.messages;
      await service.sendDisplayedMarker(peer, '1');
      service
        ..state = ConnectionStatus.connected
        ..sendReadReceipts = false;
      await service.sendDisplayedMarker(peer, '1');
      expect(messages.markers, isEmpty);
      service.sendReadReceipts = true;
      messages.fail = true;
      await expectLater(
        service.sendDisplayedMarker(peer, '1'),
        throwsStateError,
      );
      messages.fail = false;
      await service.sendDisplayedMarker(peer, '1');
      expect(messages.markers, hasLength(1));
    },
  );
}
