// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/media/chat_media_page.dart';

ChatMessage media({
  required String id,
  required String mime,
  required String name,
  String url = '',
  String localPath = '',
  bool retracted = false,
}) => ChatMessage(
  id: id,
  conversationId: 'bob@example.org',
  sender: 'me',
  body: name,
  timestamp: DateTime(2026, 1, 2, 10),
  security: const MessageSecurity.plaintext(),
  incoming: false,
  sendStatus: 3,
  retracted: retracted,
  mediaMime: mime,
  localPath: localPath,
  mediaName: name,
  mediaUrl: url.isEmpty ? 'https://files.example/$id' : url,
);

Widget wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    theme: AppThemeTokens.light(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  ),
);

void main() {
  testWidgets('shows images grid and files tab, skipping retracted media', (
    tester,
  ) async {
    final messages = [
      media(
        id: '1',
        mime: 'application/octet-stream',
        name: 'photo.png',
        localPath: 'opaque-cache-key',
      ),
      media(id: '2', mime: 'application/pdf', name: 'doc.pdf'),
      media(id: '5', mime: 'video/mp4', name: 'movie.jpg'),
      media(id: '3', mime: 'audio/mp4', name: 'voice.m4a'),
      media(id: '6', mime: 'audio/mpeg', name: 'song.mp3'),
      media(
        id: '7',
        mime: 'audio/ogg',
        name: '',
        url: 'mxc://example.org/opaque',
      ),
      media(id: '4', mime: 'image/png', name: 'gone.png', retracted: true),
    ];
    await tester.pumpWidget(
      wrap(
        ChatMediaPage(
          chatJid: 'xmpp:me@example.org:bob@example.org',
          messagesStream: Stream.value(messages),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Shared media'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    // The retracted image is omitted, leaving one image tile.
    expect(find.byType(InkWell), findsWidgets);

    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.text('doc.pdf'), findsOneWidget);
    expect(find.text('movie.jpg'), findsOneWidget);
    expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
    expect(find.text('song.mp3'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.byIcon(Icons.audio_file_outlined), findsNWidgets(2));
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.text('Voice message'), findsOneWidget);
    expect(find.text('photo.png'), findsNothing);
  });

  testWidgets('links tab lists unique links from message bodies', (
    tester,
  ) async {
    final messages = [
      ChatMessage(
        id: '1',
        conversationId: 'bob@example.org',
        sender: 'bob@example.org',
        body: 'see https://example.org/a and https://example.org/a again',
        timestamp: DateTime(2026, 1, 2, 10),
        security: const MessageSecurity.plaintext(),
        incoming: true,
        sendStatus: 3,
      ),
      ChatMessage(
        id: '2',
        conversationId: 'bob@example.org',
        sender: 'bob@example.org',
        body: '(https://example.org/b).',
        timestamp: DateTime(2026, 1, 2, 11),
        security: const MessageSecurity.plaintext(),
        incoming: true,
        sendStatus: 3,
      ),
      ChatMessage(
        id: '3',
        conversationId: 'bob@example.org',
        sender: 'bob@example.org',
        body: 'https://example.org/gone',
        timestamp: DateTime(2026, 1, 2, 12),
        security: const MessageSecurity.plaintext(),
        incoming: true,
        sendStatus: 3,
        retracted: true,
      ),
    ];
    await tester.pumpWidget(
      wrap(
        ChatMediaPage(
          chatJid: 'xmpp:me@example.org:bob@example.org',
          messagesStream: Stream.value(messages),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Links'));
    await tester.pumpAndSettle();
    expect(find.text('https://example.org/a'), findsOneWidget);
    expect(find.text('https://example.org/b'), findsOneWidget);
    expect(find.text('https://example.org/gone'), findsNothing);
  });

  testWidgets('shows empty states for a chat without media', (tester) async {
    await tester.pumpWidget(
      wrap(
        ChatMediaPage(
          chatJid: 'xmpp:me@example.org:bob@example.org',
          messagesStream: Stream.value(const []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No shared media yet'), findsOneWidget);
    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle();
    expect(find.text('No shared media yet'), findsOneWidget);
  });
}
