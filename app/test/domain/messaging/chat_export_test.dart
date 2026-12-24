// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/chat_export.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';

ChatMessage msg({
  required String id,
  required String body,
  required DateTime ts,
  bool incoming = true,
  bool retracted = false,
  MessageSecurity security = const MessageSecurity.plaintext(),
  String mediaName = '',
  String mediaUrl = '',
  DateTime? editedAt,
}) => ChatMessage(
  id: id,
  conversationId: 'bob@example.org',
  sender: incoming ? 'bob@example.org' : 'me',
  body: body,
  timestamp: ts,
  security: security,
  incoming: incoming,
  sendStatus: 3,
  retracted: retracted,
  mediaName: mediaName,
  mediaUrl: mediaUrl,
  editedAt: editedAt,
);

void main() {
  test('chat export renders header, flags, media and deletions', () {
    final messages = [
      msg(
        id: '1',
        body: 'hello',
        ts: DateTime(2026, 1, 2, 10, 5, 3),
        incoming: false,
        security: const MessageSecurity.encrypted(EncryptionScheme.pqOmemo),
      ),
      msg(
        id: '2',
        body: 'edited body',
        ts: DateTime(2026, 1, 2, 10, 6, 0),
        editedAt: DateTime(2026, 1, 2, 10, 7),
      ),
      msg(
        id: '3',
        body: '',
        ts: DateTime(2026, 1, 2, 10, 8, 0),
        mediaName: 'photo.png',
        mediaUrl: 'https://files.example/abc',
      ),
      msg(
        id: '4',
        body: 'secret',
        ts: DateTime(2026, 1, 2, 10, 9, 0),
        retracted: true,
      ),
    ];
    final out = formatChatExport(
      title: 'Bob',
      peer: 'bob@example.org',
      messages: messages,
      exportedAt: DateTime(2026, 12, 20, 2, 30, 9),
    );
    expect(out, contains('Chat: Bob'));
    expect(out, contains('Peer: bob@example.org'));
    expect(out, contains('Messages: 4'));
    expect(out, contains('[2026-01-02 10:05:03] Me (PQ):\nhello'));
    expect(out, contains('[2026-01-02 10:06:00] Them (edited):\nedited body'));
    expect(out, contains('[file: photo.png]'));
    expect(out, contains('[message deleted]'));
    expect(out, isNot(contains('secret')));
  });
}
