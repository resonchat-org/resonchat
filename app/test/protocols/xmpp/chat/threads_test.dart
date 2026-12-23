// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/protocols/xmpp/chat/threads.dart';

void main() {
  group('forkNullThreadId', () {
    test('keeps an existing thread', () {
      expect(
        forkNullThreadId(
          isGroup: true,
          targetThreadId: 't1',
          targetReplyId: 'm1',
          messages: const [],
        ),
        't1',
      );
    });

    test('returns null outside a MUC when target has no thread', () {
      expect(
        forkNullThreadId(
          isGroup: false,
          targetThreadId: '',
          targetReplyId: 'm1',
          messages: [(replyTo: 'm1', threadId: 't2')],
        ),
        isNull,
      );
    });

    test('adopts a reply sibling thread in a MUC', () {
      expect(
        forkNullThreadId(
          isGroup: true,
          targetThreadId: '',
          targetReplyId: 'root',
          messages: [
            (replyTo: 'other', threadId: 'nope'),
            (replyTo: 'root', threadId: 'adopted'),
          ],
        ),
        'adopted',
      );
    });
  });

  test('XMPP membership follows the thread ID independently of replies', () {
    ChatMessage row(String id, String thread, {String replyTo = ''}) =>
        ChatMessage(
          id: id,
          eventId: id,
          conversationId: 'room',
          sender: 'alice',
          body: id,
          timestamp: DateTime.utc(2026),
          security: const MessageSecurity.plaintext(),
          incoming: true,
          sendStatus: 0,
          threadId: thread,
          replyTo: replyTo,
        );
    final rows = [
      row('parent', ''),
      row('reply', 't', replyTo: 'parent'),
      row('other', 'u'),
      row('standalone', 't'),
    ];
    expect(xmppThreadMessages('t', rows).map((m) => m.id), [
      'reply',
      'standalone',
    ]);
  });

  test('newThreadId looks like a UUID', () {
    final id = newThreadId();
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(id),
      isTrue,
    );
  });
}
