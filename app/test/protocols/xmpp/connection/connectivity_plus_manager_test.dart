// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/protocols/xmpp/connection/connectivity_plus_manager.dart';

class _Network extends Fake implements Connectivity {
  final changes = StreamController<List<ConnectivityResult>>.broadcast(
    sync: true,
  );
  var probe = Completer<List<ConnectivityResult>>();

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => changes.stream;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() => probe.future;
}

void main() {
  late _Network network;
  late ConnectivityPlusConnectivityManager manager;
  setUp(() {
    network = _Network();
    manager = ConnectivityPlusConnectivityManager(connectivity: network);
    addTearDown(network.changes.close);
    addTearDown(manager.dispose);
  });

  test('live transitions supersede stale startup and login probes', () async {
    final start = manager.start();
    final login = manager.waitForConnection();
    network.changes.add([ConnectivityResult.wifi]);
    network.probe.complete([ConnectivityResult.none]);
    await start;
    await login.timeout(const Duration(seconds: 1));
    expect(manager.isOnline, isTrue);
    final switches = <void>[];
    final sub = manager.networkChanges.listen(switches.add);
    addTearDown(sub.cancel);
    network.changes.add([ConnectivityResult.wifi, ConnectivityResult.wifi]);
    network.changes.add([ConnectivityResult.mobile]);
    await pumpEventQueue();
    expect(switches, hasLength(1));
  });

  test(
    'stop releases a pending probe and prevents a late subscription',
    () async {
      final start = manager.start();
      final login = manager.waitForConnection();
      await manager.stop();
      await login.timeout(const Duration(seconds: 1));
      network.probe.complete([ConnectivityResult.none]);
      await start;
      expect(network.changes.hasListener, isFalse);
    },
  );
}
