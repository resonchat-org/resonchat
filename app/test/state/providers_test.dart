// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/state/providers.dart';

class _Outbox extends Fake implements Outbox {
  @override
  bool online = true;
}

class _Session extends Fake implements AccountSession, MessagingService {
  int checks = 0;

  @override
  MessagingService messaging(String id, {SendOptions? options}) => this;

  @override
  Future<bool> isUploadAvailable() async {
    checks++;
    return false;
  }
}

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);
  final box = _Outbox();
  _Session? current = _Session();

  @override
  AccountSession? session(String id) => current;

  @override
  Outbox outbox(String id) => box;

  void refresh() => notifyListeners();
}

void main() {
  test('upload discovery follows session and online changes only', () async {
    final hub = _Hub();
    installAccountHub(hub);
    addTearDown(hub.dispose);
    final container = ProviderContainer.test();
    const chat = ChatRef(accountId: 'one', conversationId: 'room');
    final provider = uploadAvailableProvider(chat.key);
    container.listen(provider, (_, _) {});
    Future<bool> refresh() {
      hub.refresh();
      return container.read(provider.future);
    }

    expect(await container.read(provider.future), isFalse);
    expect(await refresh(), isFalse);
    expect(hub.current!.checks, 1);
    hub.box.online = false;
    expect(await refresh(), isTrue);
    hub.box.online = true;
    expect(await refresh(), isFalse);
    expect(hub.current!.checks, 2);
    hub.current = _Session();
    expect(await refresh(), isFalse);
    expect(hub.current!.checks, 1);
    hub.current = null;
    expect(await refresh(), isFalse);
  });
}
