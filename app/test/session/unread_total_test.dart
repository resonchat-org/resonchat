// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/conversation/unread_total.dart';

class _Account implements Account {
  @override
  final String id = 'a';
  @override
  ProtocolId get protocol => ProtocolId.xmpp;
  @override
  String get userId => 'me@example.org';
  @override
  String get displayName => '';
  @override
  String get label => 'me';
  @override
  bool get enabled => true;
}

AccountChat entry(String id, int unread, ChatNotifyMode mode) => AccountChat(
  account: _Account(),
  chat: Conversation(
    id: id,
    conversationName: id,
    lastActivity: DateTime(2026),
    unreadCount: unread,
    notifyMode: mode,
  ),
);

void main() {
  test('sums unread counts from non-silenced conversations', () {
    expect(
      totalUnreadOf([
        entry('a@x', 2, ChatNotifyMode.all),
        entry('b@x', 3, ChatNotifyMode.all),
        entry('c@x', 5, ChatNotifyMode.never),
        entry('d@x', 4, ChatNotifyMode.highlights),
        entry('e@x', 0, ChatNotifyMode.all),
      ]),
      5,
    );
    expect(totalUnreadOf(const []), 0);
  });
}
