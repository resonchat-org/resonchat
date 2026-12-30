// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/roster/channel_discovery.dart';

class _PendingClient extends http.BaseClient {
  final reply = Completer<http.StreamedResponse>();
  int closes = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => reply.future;

  @override
  void close() => closes++;
}

class _Disco extends Fake implements DiscoManager {
  int lists = 0, infos = 0;
  void Function()? onInfo;

  @override
  List<JID> get mucServices => [JID.fromString('rooms.example.org')];

  @override
  Future<Result<StanzaError, List<DiscoItem>>> discoItemsQuery(
    JID entity, {
    String? node,
    bool shouldEncrypt = false,
  }) async {
    lists++;
    return Result([
      for (final id in [1, 1, 2, 3, 4, 5])
        DiscoItem(jid: JID.fromString('room$id@rooms.example.org')),
    ]);
  }

  @override
  Future<Result<StanzaError, DiscoInfo>> discoInfoQuery(
    JID entity, {
    String? node,
    bool shouldEncrypt = false,
    bool shouldCache = true,
  }) async {
    infos++;
    onInfo?.call();
    return Result(DiscoInfo([], [], [], null, entity));
  }
}

class _Xmpp extends Fake implements XmppService {
  @override
  _Disco disco = _Disco();
}

void main() {
  test(
    'directory filters reuse one deduplicated scan per connection',
    () async {
      final xmpp = _Xmpp();
      final service = ChannelDiscoveryService(xmpp: xmpp);
      Future<List<PublicChannel>> search(String query) =>
          service.discover(query, method: ChannelDiscoveryMethod.localServer);
      final pages = await Future.wait([search(''), search('Room2')]);
      expect(pages.first, hasLength(5));
      expect(pages.last.single.address, 'room2@rooms.example.org');
      expect(await search('Room3'), hasLength(1));
      expect((xmpp.disco.lists, xmpp.disco.infos), (1, 5));
      xmpp.disco = _Disco()..onInfo = service.dispose;
      expect(await search(''), isEmpty);
      expect(xmpp.disco.infos, inInclusiveRange(1, 4));
    },
  );

  test(
    'public directory retries errors without caching a false empty result',
    () async {
      var calls = 0;
      final service = ChannelDiscoveryService(
        xmpp: _Xmpp(),
        clientFactory: () => MockClient(
          (_) async => ++calls == 1
              ? http.Response('', 503)
              : http.Response(
                  '{"result":{"items":[{"address":"room@example.org"}]}}',
                  200,
                ),
        ),
      );
      Future<List<PublicChannel>> search() => service.discover(
        'room',
        method: ChannelDiscoveryMethod.jabberNetwork,
      );
      await expectLater(search(), throwsA(isA<http.ClientException>()));
      expect(await search(), hasLength(1));
      expect(await search(), hasLength(1));
      expect(calls, 2);
    },
  );

  testWidgets(
    'closing the directory cancels a request and ignores late results',
    (tester) async {
      final client = _PendingClient();
      final service = ChannelDiscoveryService(
        xmpp: _Xmpp(),
        clientFactory: () => client,
      );
      final pending = service.discover(
        '',
        method: ChannelDiscoveryMethod.jabberNetwork,
      );
      service.dispose();
      expect(client.closes, 1);
      client.reply.complete(http.StreamedResponse(const Stream.empty(), 200));
      await tester.pump();
      expect(await pending, isEmpty);
      expect(client.closes, 1);
    },
  );

  testWidgets('a stalled directory request expires and permits a retry', (
    tester,
  ) async {
    final clients = <_PendingClient>[];
    final service = ChannelDiscoveryService(
      xmpp: _Xmpp(),
      clientFactory: () {
        final client = _PendingClient();
        clients.add(client);
        return client;
      },
    );
    Future<List<PublicChannel>> search() =>
        service.discover('', method: ChannelDiscoveryMethod.jabberNetwork);
    final expired = expectLater(search(), throwsA(isA<TimeoutException>()));
    await tester.pump(const Duration(seconds: 21));
    await expired;
    expect(clients.single.closes, 1);
    final retry = search();
    expect(clients, hasLength(2));
    clients.last.reply.complete(
      http.StreamedResponse(
        Stream.value(
          '{"items":[{"address":"a@example.org","nusers":"42"}]}'.codeUnits,
        ),
        200,
      ),
    );
    await tester.pump();
    expect((await retry).single.numberOfUsers, 42);
    service.dispose();
  });

  test('PublicChannel.fromMuclumbusJson maps API fields', () {
    final room = PublicChannel.fromMuclumbusJson({
      'address': 'conversations@conference.siacs.eu',
      'name': 'Conversations',
      'description': 'The very last word in instant messaging.',
      'language': 'en',
      'nusers': 669,
    });
    expect(room, isNotNull);
    expect(room!.address, 'conversations@conference.siacs.eu');
    expect(room.displayName, 'Conversations');
    expect(room.numberOfUsers, 669);
    expect(room.matches('siacs'), isTrue);
    expect(room.matches('zzz'), isFalse);
  });

  test('ChannelDiscoveryMethod defaults to jabber network', () {
    expect(
      ChannelDiscoveryMethod.parse(null),
      ChannelDiscoveryMethod.jabberNetwork,
    );
    expect(
      ChannelDiscoveryMethod.parse('local_server'),
      ChannelDiscoveryMethod.localServer,
    );
  });
}
