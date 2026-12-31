// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/ui_features/chat/message/reply_quote.dart';

ChatMessage _msg({
  String sender = 'fkumffku@anoxinon.me',
  bool incoming = true,
  bool isPoll = false,
  String body = '',
  String replyTo = '',
  String replyBody = '',
  String replyAuthor = '',
  RoomRecipient? recipient,
  bool retracted = false,
  String eventId = 's1',
}) {
  return ChatMessage(
    id: '0',
    conversationId: 'fkumffku@anoxinon.me',
    sender: sender,
    eventId: eventId,
    privateRecipient: recipient,
    serverId: '',
    body: body,
    timestamp: DateTime(2026, 10, 24, 11, 17),
    security: const MessageSecurity.plaintext(),
    incoming: incoming,
    isPoll: isPoll,
    sendStatus: 0,
    deliveryError: '',
    retracted: retracted,
    retractedBy: '',
    retractedReason: '',
    replyTo: replyTo,
    replyBody: replyBody,
    replyAuthor: replyAuthor,
    forwardFrom: '',
    forwardAuthor: '',
    forwardBody: '',
    forwardOriginId: '',
    mediaUrl: '',
    mediaMime: '',
    mediaName: '',
    localPath: '',
    mentionsMe: false,
    threadId: '',
    threadParent: '',
  );
}

void main() {
  group('splitting the leading quote block', () {
    test('separates a one-line quote from the reply', () {
      final split = splitLeadingQuote('> 999\nProbe received')!;
      expect(split.quote, '999');
      expect(split.body, 'Probe received');
    });

    test('keeps a multi-line quote together', () {
      final split = splitLeadingQuote('> first\n> second\nanswer')!;
      expect(split.quote, 'first\nsecond');
      expect(split.body, 'answer');
    });

    test('drops the blank line Conversations puts after the quote', () {
      final split = splitLeadingQuote('> quoted\n\nanswer')!;
      expect(split.quote, 'quoted');
      expect(split.body, 'answer');
    });

    test('leaves a body without a quote alone', () {
      expect(splitLeadingQuote('just text'), isNull);
      expect(splitLeadingQuote('>not a fallback?'), isNotNull);
    });
  });

  group('resolving a reply card', () {
    test('a stanza id collision cannot pull an unrelated PM into a quote', () {
      const alice = (room: 'room@example.org', nick: 'Alice', identity: 'id:a');
      const other = (room: 'room@example.org', nick: 'Alice', identity: 'id:b');
      final target = _msg(body: 'private', recipient: alice);
      for (final route in [null, other, alice]) {
        final reply = replyPresentation(
          _msg(body: 'answer', replyTo: target.eventId, recipient: route),
          quoted: target,
          isGroup: true,
          peerName: 'Room',
          selfLabel: 'Me',
        );
        expect(reply.quote, route == alice ? 'private' : '');
      }
    });

    ReplyPresentation incoming(String body) => replyPresentation(
      _msg(body: body, replyAuthor: 'sender'),
      quoted: null,
      isGroup: true,
      peerName: 'Room',
      selfLabel: 'You',
    );

    test('a text-only reply has a quote but no inferred author', () {
      for (final marker in ['>', '»']) {
        final reply = incoming('$marker first\n$marker second\n\nanswer');
        expect(reply.quote, 'first\nsecond');
        expect(reply.body, 'answer');
        expect(reply.author, isEmpty);
      }
    });

    test('only removes the outer markers and the separator on CRLF input', () {
      final reply = incoming('» > nested\r\n» quoted\r\n\r\n  answer');
      expect(reply.quote, '> nested\r\nquoted');
      expect(reply.body, '  answer');
    });

    test('outgoing text and poll content keep their leading quote', () {
      const body = '> quoted\n\nanswer';
      for (final message in [
        _msg(body: body, incoming: false),
        _msg(body: body, isPoll: true),
      ]) {
        final reply = replyPresentation(
          message,
          quoted: null,
          isGroup: false,
          peerName: 'Alice',
          selfLabel: 'You',
        );
        expect(reply.body, body);
        expect(reply.quote, isEmpty);
      }
    });

    test('ordinary text and standalone quotes stay in the message body', () {
      for (final body in [
        'just text',
        '> quoted\n> another line',
        'before\n> quoted\nafter',
        '>= 10\nitems',
        '> \nempty quote',
        '```\n> example\n```',
      ]) {
        final reply = incoming(body);
        expect(reply.body, body);
        expect(reply.quote, isEmpty);
        expect(reply.author, isEmpty);
      }
    });

    test('a legacy row gets the quote back and loses it from the bubble', () {
      final message = _msg(
        body: '> 999\nProbe received',
        replyTo: 'target',
        replyBody: 'Probe received',
        replyAuthor: 'fkumffku@anoxinon.me',
      );
      final target = _msg(eventId: 'target', body: '999', incoming: false);
      final reply = replyPresentation(
        message,
        quoted: target,
        isGroup: false,
        peerName: 'fkumffku',
        selfLabel: 'You',
      );
      expect(reply.body, 'Probe received');
      expect(reply.quote, '999');
      // The target is ours, so the quote is ours, not the replying peer.
      expect(reply.author, 'You');
    });

    test('names the peer when the quoted message is theirs', () {
      final message = _msg(
        body: 'answer',
        replyTo: 'target',
        replyBody: 'quoted',
      );
      final target = _msg(eventId: 'target', body: 'quoted');
      final reply = replyPresentation(
        message,
        quoted: target,
        isGroup: false,
        // No roster name: monocles falls back to the local part, not the JID.
        peerName: 'fkumffku@anoxinon.me',
        selfLabel: 'You',
      );
      expect(reply.quote, 'quoted');
      expect(reply.author, 'fkumffku');
    });

    test('a group quote names the quoted occupant', () {
      final message = _msg(
        body: 'answer',
        replyTo: 'target',
        replyBody: 'quoted',
      );
      final target = _msg(
        eventId: 'target',
        sender: 'room@muc.example/alice',
        body: 'quoted',
      );
      final reply = replyPresentation(
        message,
        quoted: target,
        isGroup: true,
        peerName: 'Room',
        selfLabel: 'me',
      );
      expect(reply.author, 'alice');
    });

    test('falls back to the stored quote when the target is gone', () {
      final message = _msg(
        body: 'answer',
        replyTo: 'gone',
        replyBody: 'the original',
      );
      final reply = replyPresentation(
        message,
        quoted: null,
        isGroup: false,
        peerName: 'fkumffku',
        selfLabel: 'You',
      );
      expect(reply.quote, 'the original');
      // A stored bare JID is not a display name.
      expect(reply.author, '');
    });

    test('the old no-offset duplicate is repaired from the target', () {
      final message = _msg(
        body: 'my answer',
        replyTo: 'target',
        replyBody: 'my answer',
      );
      final target = _msg(eventId: 'target', body: 'the original');
      final reply = replyPresentation(
        message,
        quoted: target,
        isGroup: false,
        peerName: 'fkumffku',
        selfLabel: 'You',
      );
      expect(reply.quote, 'the original');
      expect(reply.body, 'my answer');
    });
  });
}
