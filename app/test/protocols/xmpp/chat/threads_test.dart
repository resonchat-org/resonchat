// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show XMLNode, stanzaXmlns;

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/protocols/xmpp/chat/threads.dart';

void main() {
  group('threadNode / threadDataFromStanza', () {
    test('round-trips id and parent', () {
      final node = threadNode(id: 'abc-123', parent: 'parent-1');
      expect(node.tag, 'thread');
      expect(node.attributes['xmlns'], stanzaXmlns);
      expect(node.innerText(), 'abc-123');
      expect(node.attributes['parent'], 'parent-1');

      final stanza = XMLNode(
        tag: 'message',
        attributes: {'xmlns': stanzaXmlns},
        children: [node],
      );
      final parsed = threadDataFromStanza(stanza)!;
      expect(parsed.id, 'abc-123');
      expect(parsed.parent, 'parent-1');
    });

    test('omits empty parent', () {
      final node = threadNode(id: 'only');
      expect(node.attributes.containsKey('parent'), isFalse);
    });
  });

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
