// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/platform/android_keepalive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.resonchat.resonchat/keepalive');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<(String, int?, int?)> calls;

  setUp(() async {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments is Map
          ? call.arguments as Map
          : const <Object?, Object?>{};
      calls.add((
        call.method,
        (arguments['enabledAccounts'] as num?)?.toInt(),
        (arguments['connectedAccounts'] as num?)?.toInt(),
      ));
      return null;
    });
    await AndroidKeepAlive.stop();
    calls.clear();
  });

  tearDown(() async {
    await AndroidKeepAlive.stop();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('start carries counts and live updates are deduplicated', () async {
    await AndroidKeepAlive.start(enabledAccounts: 2, connectedAccounts: 1);
    expect(calls, [('start', 2, 1)]);
    calls.clear();
    await AndroidKeepAlive.updateStatus(
      enabledAccounts: 2,
      connectedAccounts: 1,
    );
    expect(calls, isEmpty);
    await AndroidKeepAlive.updateStatus(
      enabledAccounts: 2,
      connectedAccounts: 2,
    );
    expect(calls, [('updateStatus', 2, 2)]);
  });

  test(
    'status updates after stop cannot reach or restart the service',
    () async {
      await AndroidKeepAlive.start(enabledAccounts: 1, connectedAccounts: 0);
      calls.clear();
      await AndroidKeepAlive.stop();
      expect(calls, [('stop', null, null)]);
      calls.clear();
      await AndroidKeepAlive.updateStatus(
        enabledAccounts: 1,
        connectedAccounts: 1,
      );
      expect(calls, isEmpty);
    },
  );

  test(
    'start without counts leaves existing state to the native service',
    () async {
      await AndroidKeepAlive.start(enabledAccounts: 2, connectedAccounts: 1);
      calls.clear();
      await AndroidKeepAlive.start();
      expect(calls, [('start', null, null)]);
    },
  );

  test(
    'a fresh start re-sends counts even when they match before stop',
    () async {
      await AndroidKeepAlive.start(enabledAccounts: 2, connectedAccounts: 0);
      await AndroidKeepAlive.stop();
      calls.clear();
      await AndroidKeepAlive.start(enabledAccounts: 2, connectedAccounts: 0);
      expect(calls, [('start', 2, 0)]);
    },
  );
}
