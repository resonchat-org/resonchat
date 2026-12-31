// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_features/chat/stickers/message_sticker_actions.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_message_view.dart';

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
  test('Matrix stickers without declared dimensions or MIME can be shown and saved', () {
    const meta = StickerMessageMeta(description: 'cat');
    final m = message(
      url: 'mxc://example.org/photo',
      mime: '',
      name: meta.encode(),
    );
    final bytes = img.encodePng(img.Image(width: 16, height: 8));
    expect(canSaveChatImageToStickers(m), isTrue);
    expect(canDisplaySticker(m, meta, bytes), isTrue);
    expect(
      canDisplaySticker(
        message(name: meta.encode(), url: '', localPath: 'cached-sticker'),
        meta,
        bytes,
      ),
      isTrue,
    );
    expect(canDisplaySticker(m, meta, Uint8List.fromList([1, 2, 3])), isFalse);
    expect(canDisplaySticker(message(), meta, bytes), isFalse);
  });

  testWidgets('disabled previews leave a manual sticker download action', (
    tester,
  ) async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    await savePreviewMaxFileSize(0);
    final meta = StickerMessageMeta(
      description: 'a long fallback description ' * 8,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: StickerMessageView(
              message: message(
                name: meta.encode(),
                url: 'mxc://example.org/cat',
              ),
              chatKey: 'account\x1fbob@example.org',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ClipRRect), findsOneWidget);
    expect(find.byTooltip('Tap to download'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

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
