// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:resonchat/net/app_network_io.dart';

void main() {
  test(
    'suspending blocks sockets and interrupts a live HTTP request',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final network = AppNetwork();
      final client = network.createHttpClient();
      addTearDown(client.close);
      final uri = Uri.http('127.0.0.1:${server.port}', '/');
      final requests = StreamIterator(server);
      final first = expectLater(
        client.get(uri),
        throwsA(isA<http.ClientException>()),
      );
      await requests.moveNext();
      network.suspend();
      await first;
      await expectLater(client.get(uri), throwsA(isA<http.ClientException>()));
      await expectLater(
        network.openTcp('127.0.0.1', server.port),
        throwsA(isA<SocketException>()),
      );
      network.resume();
      final second = client.get(uri);
      await requests.moveNext();
      await requests.current.response.close();
      expect((await second).statusCode, 200);
      await requests.cancel();
    },
  );
}
