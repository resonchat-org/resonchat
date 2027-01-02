// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/platform/app_notifications.dart';

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);
  final owner = _Session();
  @override
  AccountSession? session(String id) => id == 'account' ? owner : null;
}

class _Session extends Fake implements AccountSession, ConversationService {
  @override
  ConversationService get conversations => this;
  late Future<Uint8List?> Function(String) load;
  @override
  Future<Uint8List?> cachedAvatar(String id) => load(id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  const chat = ChatRef(
    accountId: 'account',
    conversationId: 'room@example.org',
  );
  final png = Uint8List.fromList([1, 2, 3]);
  final shown = <Map>[];
  late _Hub hub;
  late GlobalDatabase prefs;
  var rejectImage = false;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    hub = _Hub();
    installAccountHub(hub);
    addTearDown(hub.dispose);
    hub.owner.load = (id) async => id == chat.conversationId ? png : null;
    prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    shown.clear();
    rejectImage = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(plugin, (call) async {
      if (call.method == 'show') {
        shown.add(call.arguments as Map);
        if (rejectImage && shown.length == 1) {
          throw PlatformException(code: 'invalid_icon');
        }
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(plugin, null));
  });

  Future<void> post({bool call = false}) => AppNotifications.instance.post(
    accountId: chat.accountId,
    chatJid: chat.conversationId,
    title: 'Room',
    body: 'Hello',
    call: call,
  );
  Map details(Map entry) => entry['platformSpecifics'] as Map;

  test(
    'messages and calls keep their payload, sound and channel with the photo',
    () async {
      await post();
      await post(call: true);
      expect(shown, hasLength(2));
      for (final entry in shown) {
        expect(entry['payload'], chat.key);
        expect(entry['body'], 'Hello');
        expect(details(entry)['largeIcon'], png);
      }
      expect(details(shown.first)['channelId'], 'messages');
      final style = details(shown.first)['styleInformation'] as Map;
      final incoming = (style['messages'] as List).single as Map;
      expect(incoming['text'], 'Hello');
      expect(incoming['person']['name'], 'Room');
      expect(incoming['person']['icon'], png);
      expect(style['person']['icon'], isNull);
      expect(details(shown.last)['channelId'], 'incoming_calls');
      expect(details(shown.last)['styleInformation']['messages'], isNull);
      expect(details(shown.last)['playSound'], isFalse);
    },
  );

  test(
    'missing thumbnails use a local initial until the photo is cached',
    () async {
      hub.owner.load = (_) async => null;
      await post();
      final fallback = details(shown.single)['largeIcon'] as Uint8List;
      final image = img.decodePng(fallback)!;
      expect(image.width, image.height);
      expect(image.getPixel(0, 0).a, 0);
      expect(image.getPixel(image.width ~/ 2, image.height ~/ 2).a, 255);
      hub.owner.load = (_) async => png;
      await post();
      expect(details(shown.last)['largeIcon'], png);
      expect(shown.first['id'], shown.last['id']);
    },
  );

  test('name-only notifications do not even read the photo', () async {
    await prefs.preferencesDao.setNotificationPreviewEnabled(false);
    var read = false;
    hub.owner.load = (_) async {
      read = true;
      return png;
    };
    await post();
    expect(read, isFalse);
    expect(shown.single['body'], isEmpty);
    expect(details(shown.single)['largeIcon'], isNull);
    expect(details(shown.single)['styleInformation']['messages'], isNull);
  });

  test(
    'a rejected image retries once without changing the notification',
    () async {
      rejectImage = true;
      await post();
      expect(shown, hasLength(2));
      expect(shown.last['id'], shown.first['id']);
      expect(details(shown.first)['largeIcon'], png);
      expect(details(shown.last)['largeIcon'], isNull);
      expect(shown.last['body'], 'Hello');
    },
  );

  test('a late photo cannot revive a dismissed notification', () async {
    final started = Completer<void>();
    final pending = Completer<Uint8List?>();
    hub.owner.load = (_) {
      started.complete();
      return pending.future;
    };
    final posting = post();
    await started.future;
    await AppNotifications.instance.cancelChat(
      accountId: chat.accountId,
      chatJid: chat.conversationId,
    );
    pending.complete(png);
    await posting;
    expect(shown, isEmpty);
  });
}
