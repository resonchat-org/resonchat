// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/ui_features/chat/message_sticker_actions.dart';

ChatMessage message({
  String mime = 'image/png',
  String name = 'photo.png',
  String url = 'https://files.example/photo.png',
  String localPath = '',
  bool retracted = false,
}) => ChatMessage(
  id: '1',
  conversationId: 'bob@example.org',
  sender: 'bob@example.org',
  body: name,
  timestamp: DateTime(2026, 1, 2, 10),
  security: const MessageSecurity.plaintext(),
  incoming: true,
  sendStatus: 3,
  mediaMime: mime,
  mediaName: name,
  mediaUrl: url,
  localPath: localPath,
  retracted: retracted,
);

void main() {
  test('remote chat images can be added to stickers', () {
    expect(canSaveChatImageToStickers(message()), isTrue);
  });

  test('non-images and retracted events are not offered', () {
    expect(
      canSaveChatImageToStickers(
        message(mime: 'application/pdf', name: 'doc.pdf'),
      ),
      isFalse,
    );
    expect(canSaveChatImageToStickers(message(retracted: true)), isFalse);
    expect(
      canSaveChatImageToStickers(
        message(url: '', name: 'photo.png', localPath: 'cache://photo'),
      ),
      isTrue,
      reason: 'a locally cached image needs no URL',
    );
  });
}
