// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/sticker.dart';

const id = (accountId: 'a', conversationId: 'room', token: 'one');

void main() {
  test(
    'extensionless GIFs retain their type across attachment submissions',
    () {
      final gif = 'GIF89a'.codeUnits;
      expect(AttachmentContent(gif, fileName: 'file').mimeType, 'image/gif');
      expect(
        AttachmentContent(
          gif,
          fileName: 'file',
          mimeType: 'application/octet-stream',
        ).mimeType,
        'application/octet-stream',
      );
    },
  );

  test('an incomplete target never becomes a public or unthreaded send', () {
    const text = TextContent('hello');
    expect(
      () => OutgoingMessage(id, text, privateRecipient: ' '),
      throwsArgumentError,
    );
    expect(
      () => OutgoingMessage(id, text, thread: (id: '', parent: 'x')),
      throwsArgumentError,
    );
    expect(
      () => OutgoingMessage((
        accountId: '',
        conversationId: 'room',
        token: 'one',
      ), text),
      throwsArgumentError,
    );
  });

  test('the submitted bytes survive changes to the picker selection', () {
    final bytes = Uint8List.fromList([1, 2]);
    final attachment = AttachmentContent(bytes, fileName: 'file');
    final sticker = StickerContent(
      OutgoingSticker(bytes, asImage: true, resourceId: 3),
    );
    bytes[0] = 0;
    expect(attachment.bytes, [1, 2]);
    expect(sticker.sticker.bytes, [1, 2]);
    expect(sticker.sticker.resourceId, 3);
    expect(() => attachment.bytes[0] = 0, throwsUnsupportedError);
  });
}
