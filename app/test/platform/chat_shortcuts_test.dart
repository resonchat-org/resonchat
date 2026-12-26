// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/chat_shortcuts.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/security/app_lock.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('org.resonchat.resonchat/shortcuts');
  const matrix = StoredAccount(id: 'matrix', config: MatrixConfig('@me:test'));
  const xmpp = StoredAccount(
    id: 'xmpp',
    config: XmppConfig('me@example.org', '', null),
  );
  final inbox = List.generate(
    5,
    (i) => AccountChat(
      account: i.isEven ? matrix : xmpp,
      chat: Conversation(
        id: i.isEven ? '!room$i:test' : 'chat$i@example.org',
        conversationName: 'Chat $i',
        lastActivity: DateTime(2026, 1, 5 - i),
      ),
    ),
  );

  test('launcher cold and warm starts resolve active chats and respect the lock even after unlock', () async {
    final prefs = PrefsDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    final lock = AppLock.instance;
    await lock.load(prefs);
    final published = <List<dynamic>>[];
    final opened = <String>[];
    String? pending = inbox.first.ref.key;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'take') {
        final key = pending;
        pending = null;
        return key;
      }
      expect(call.method, 'replace');
      published.add(call.arguments as List<dynamic>);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final shortcuts = ChatShortcuts(opened.add);
    addTearDown(shortcuts.dispose);
    Future<void> tap(String key) async {
      pending = key;
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('available')),
        null,
      );
    }

    await Future<void>.delayed(Duration.zero);
    expect(opened, isEmpty);
    shortcuts.update(inbox);
    shortcuts.update([...inbox]);
    expect(opened, [inbox.first.ref.key]);
    expect(published.single, [
      for (final row in inbox.take(4)) [row.ref.key, row.chat.conversationName],
    ]);
    await tap('invalid');
    await tap(inbox[1].ref.key);
    expect(opened, [inbox.first.ref.key, inbox[1].ref.key]);

    await prefs.setString('pref_app_lock_enabled', '1');
    await prefs.setString('pref_app_lock_password_hash', 'test');
    await lock.load(prefs);
    expect(published.last, isEmpty);
    lock.unlock();
    shortcuts.update(inbox.reversed.toList());
    await tap(inbox.last.ref.key);
    expect(published.length, 2);
    expect(opened.length, 2);
    await prefs.setString('pref_app_lock_enabled', '0');
    await lock.load(prefs);
    expect(published.last.first, [inbox.last.ref.key, 'Chat 4']);
    shortcuts.update([]);
    expect(published.last, isEmpty);
    await tap(inbox.last.ref.key);
    expect(opened.length, 2);
  });
}
