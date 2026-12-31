// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:matrix/matrix_api_lite.dart';
import 'package:test/test.dart';

import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/media/web_preview.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/net/socks5.dart';
import 'package:resonchat/net/socks5_config.dart';

void main() {
  group('SOCKS5 CONNECT request', () {
    test('domain name uses ATYP 0x03 (DNS at the proxy)', () {
      final req = buildSocks5ConnectRequest('example.org', 5222);
      expect(req[0], 0x05);
      expect(req[1], 0x01);
      expect(req[2], 0x00);
      expect(req[3], 0x03);
      expect(req[4], 'example.org'.length);
      expect(
        utf8.decode(req.sublist(5, 5 + 'example.org'.length)),
        'example.org',
      );
      expect(req[req.length - 2], 5222 >> 8);
      expect(req[req.length - 1], 5222 & 0xff);
    });

    test('IPv4 uses ATYP 0x01', () {
      final req = buildSocks5ConnectRequest('127.0.0.1', 9050);
      expect(req[3], 0x01);
      expect(req.sublist(4, 8), [127, 0, 0, 1]);
      expect(req[8], 9050 >> 8);
      expect(req[9], 9050 & 0xff);
    });
  });

  group('SOCKS5 tunnel', () {
    late ServerSocket server;
    late AppNetwork network;
    setUp(() async {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      network = AppNetwork()
        ..config = Socks5ProxyConfig(enabled: true, port: server.port);
    });
    tearDown(() => server.close());

    Future<(Socket, StreamIterator<int>)> acceptTunnel(
      String host,
      int port,
    ) async {
      final proxy = await server.first.timeout(const Duration(seconds: 3));
      addTearDown(proxy.destroy);
      final input = StreamIterator(proxy.expand((chunk) => chunk));
      Future<List<int>> read(int size) async => [
        for (var i = 0; i < size; i++)
          if (await input.moveNext()) input.current,
      ];
      expect(await read(3), [5, 1, 0]);
      proxy.add([5, 0]);
      final request = buildSocks5ConnectRequest(host, port);
      expect(await read(request.length), request);
      return (proxy, input);
    }

    Future<String> readHttpRequest(
      Socket proxy,
      StreamIterator<int> input,
    ) async {
      proxy.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 80]);
      final headers = StringBuffer();
      while (await input.moveNext()) {
        headers.writeCharCode(input.current);
        if (headers.toString().endsWith('\r\n\r\n')) break;
      }
      return headers.toString();
    }

    test('preview sends the intranet hostname to the configured proxy', () async {
      final previous = appNetwork.config;
      addTearDown(() => appNetwork.config = previous);
      appNetwork.config = network.config;
      final fetcher = WebPreviewFetcher();
      addTearDown(fetcher.close);
      final approval = const LinkPreviewPolicy(previewsEnabled: true).mayFetch(
        context: const PreviewContext(sender: 'alice'),
        url: 'http://wiki.internal:8090/docs',
      ) as PreviewAllowed;
      final result = fetcher.fetch(approval);
      final (proxy, input) = await acceptTunnel('wiki.internal', 8090);
      expect(await readHttpRequest(proxy, input), startsWith('GET /docs '));
      const body = '<title>Wiki</title>';
      proxy.write(
        'HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: ${body.length}\r\n\r\n$body',
      );
      expect((await result).displayTitle, 'Wiki');
    });

    test('one Matrix client follows direct, SOCKS and direct routes', () async {
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      origin.listen((request) {
        request.response.write('{"versions":["direct"]}');
        unawaited(request.response.close());
      });
      final route = network.config;
      network.config = Socks5ProxyConfig.disabled;
      final client = network.createHttpClient();
      addTearDown(client.close);
      final api = MatrixApi(
        homeserver: Uri.http('127.0.0.1:${origin.port}'),
        httpClient: client,
      );
      expect((await api.getVersions()).versions, ['direct']);

      network.config = route;
      final result = api.getVersions();
      final (proxy, input) = await acceptTunnel('127.0.0.1', origin.port);
      final headers = await readHttpRequest(proxy, input);
      expect(headers, startsWith('GET /_matrix/client/versions '));
      const body = '{"versions":["proxy"]}';
      proxy.write(
        'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\n\r\n$body',
      );
      expect((await result).versions, ['proxy']);
      network.config = Socks5ProxyConfig.disabled;
      expect((await api.getVersions()).versions, ['direct']);
    });

    test(
      'a CONNECT reply and the first payload may share a TCP read',
      () async {
        final client = network.openTcp('example.org', 5222);
        final (proxy, _) = await acceptTunnel('example.org', 5222);
        proxy.add([5, 0, 0, 1, 127, 0, 0, 1, 0, 80, 42, 43]);
        await proxy.close();
        final socket = await client;
        addTearDown(socket.destroy);
        expect(await socket.expand((bytes) => bytes).toList(), [42, 43]);
      },
    );

    test('the connect deadline includes a silent proxy handshake', () async {
      final client = network.openTcp(
        'example.org',
        5222,
        timeout: const Duration(milliseconds: 200),
      );
      final proxy = await server.first;
      addTearDown(proxy.destroy);
      // Close the proxy even if the client ignores its deadline.
      final fallback = Timer(const Duration(seconds: 2), proxy.destroy);
      addTearDown(fallback.cancel);
      await expectLater(client, throwsA(isA<TimeoutException>()));
      await proxy.drain<void>().timeout(const Duration(seconds: 1));
    });
  });
}
