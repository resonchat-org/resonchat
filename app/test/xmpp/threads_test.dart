// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:moxxmpp/moxxmpp.dart' show XMLNode, stanzaXmlns;

import 'package:resonchat/ui/chat/thread_identicon.dart';
import 'package:resonchat/xmpp/chat/threads.dart';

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

  group('messageVisibleInLockedThread', () {
    test('shows same-thread rows', () {
      expect(
        messageVisibleInLockedThread(
          messageThreadId: 't1',
          lockedThreadId: 't1',
          stanzaId: 'a',
          roomStanzaId: '',
          extraIds: {},
        ),
        isTrue,
      );
    });

    test('keeps reply targets listed in extraIds', () {
      expect(
        messageVisibleInLockedThread(
          messageThreadId: '',
          lockedThreadId: 't1',
          stanzaId: 'parent',
          roomStanzaId: '',
          extraIds: {'parent'},
        ),
        isTrue,
      );
    });

    test('hides unrelated threads', () {
      expect(
        messageVisibleInLockedThread(
          messageThreadId: 'other',
          lockedThreadId: 't1',
          stanzaId: 'x',
          roomStanzaId: '',
          extraIds: {},
        ),
        isFalse,
      );
    });
  });

  group('identicon', () {
    test('hash is stable', () {
      expect(
        threadIdenticonHashSync('same-id'),
        threadIdenticonHashSync('same-id'),
      );
      expect(
        threadIdenticonHashSync('a'),
        isNot(threadIdenticonHashSync('b')),
      );
    });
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
