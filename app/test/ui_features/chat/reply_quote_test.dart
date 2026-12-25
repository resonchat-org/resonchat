// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/ui_features/chat/reply_quote.dart';

ChatMessage _msg({
  String sender = 'fkumffku@anoxinon.me',
  bool incoming = true,
  String body = '',
  String replyTo = '',
  String replyBody = '',
  String replyAuthor = '',
  bool retracted = false,
  String eventId = 's1',
}) {
  return ChatMessage(
    id: '0',
    conversationId: 'fkumffku@anoxinon.me',
    sender: sender,
    eventId: eventId,
    serverId: '',
    body: body,
    timestamp: DateTime(2026, 10, 24, 11, 17),
    security: const MessageSecurity.plaintext(),
    incoming: incoming,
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
