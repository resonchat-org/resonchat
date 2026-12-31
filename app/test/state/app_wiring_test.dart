// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/app_wiring.dart';

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);

  @override
  bool hasEnabledAccounts = false;

  @override
  ({int enabled, int connected}) get androidKeepAliveStatus =>
      (enabled: hasEnabledAccounts ? 1 : 0, connected: 0);

  void enable(bool enabled) {
    hasEnabledAccounts = enabled;
    notifyListeners();
  }
}

void main() {
  const keepalive = MethodChannel('org.resonchat.resonchat/keepalive');
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  const app = ProviderScope(
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AppWiring(child: SizedBox()),
    ),
  );
  late _Hub hub;
  late GlobalDatabase prefs;
  late Map<String, bool?> access;
  late List<String> calls;
  late Future<bool> Function() request;

  setUp(() async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    hub = _Hub();
    installAccountHub(hub);
    addTearDown(hub.dispose);
    prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    await AppLock.instance.load(prefs);
    access = {
      'enabled': false,
      'connectionEnabled': true,
      'canRequest': true,
      'posted': false,
    };
    calls = [];
    request = () async => false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(keepalive, (call) async {
      calls.add(call.method);
      if (call.method == 'notificationAccess') return access;
      if (call.method == 'start') access['posted'] = true;
      return null;
    });
    messenger.setMockMethodCallHandler(plugin, (call) async {
      calls.add(call.method);
      if (call.method == 'requestNotificationsPermission') {
        final granted = await request();
        access['enabled'] = granted;
        return granted;
      }
      return true;
    });
  });

  Future<void> mount(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
  }

  Future<void> resume(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'first enabled account requests access without an incoming message',
    (tester) async {
      await mount(tester);
      expect(calls, isEmpty);
      request = () async => true;
      hub.enable(true);
      await tester.pumpAndSettle();
      expect(calls, [
        'notificationAccess',
        'requestNotificationsPermission',
        'start',
      ]);
      expect(
        await prefs.preferencesDao.androidNotificationPromptShown(),
        isTrue,
      );
      calls.clear();
      await resume(tester);
      expect(calls, ['notificationAccess']);
    },
  );

  testWidgets(
    'restored accounts wait for unlock; denial survives restart and settings can restore visibility',
    (tester) async {
      hub.enable(true);
      await AppLock.instance.change(next: 'abcd');
      AppLock.instance.lockNow();
      await mount(tester);
      expect(calls, isEmpty);
      expect(await AppLock.instance.tryUnlock('abcd'), isTrue);
      addTearDown(() => AppLock.instance.change(current: 'abcd'));
      await tester.pumpAndSettle();
      expect(calls, ['notificationAccess', 'requestNotificationsPermission']);
      await tester.pumpWidget(const SizedBox());
      calls.clear();
      await mount(tester);
      expect(calls, ['notificationAccess']);
      access['enabled'] = true;
      access['connectionEnabled'] = false;
      await resume(tester);
      expect(calls, isNot(contains('start')));
      access['connectionEnabled'] = true;
      await resume(tester);
      expect(calls.last, 'start');
    },
  );

  testWidgets(
    'background messages never prompt; a late grant cannot revive a disabled account',
    (tester) async {
      await mount(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      hub.enable(true);
      await AppNotifications.instance.post(
        accountId: 'a',
        chatJid: 'test@example.org',
        title: 'Test',
        body: 'Hello',
      );
      expect(calls, contains('show'));
      expect(calls, isNot(contains('requestNotificationsPermission')));
      calls.clear();
      final result = Completer<bool>();
      request = () => result.future;
      await resume(tester);
      await resume(tester);
      hub.enable(false);
      result.complete(true);
      await tester.pumpAndSettle();
      expect(calls, ['notificationAccess', 'requestNotificationsPermission']);
    },
  );

  testWidgets('unavailable prompt is retried only when the system allows it', (
    tester,
  ) async {
    hub.enable(true);
    access['canRequest'] = false;
    await mount(tester);
    expect(calls, ['notificationAccess']);
    access['canRequest'] = true;
    request = () async => throw PlatformException(code: 'unavailable');
    await resume(tester);
    expect(
      await prefs.preferencesDao.androidNotificationPromptShown(),
      isFalse,
    );
    request = () async => true;
    await resume(tester);
    expect(calls.last, 'start');
  });
}
