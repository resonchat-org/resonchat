// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/link_previews.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/link_preview_card.dart';
import 'package:resonchat/ui_features/chat/message/linkified_text.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';

void main() {
  for (final dark in [true, false]) {
    testWidgets('manual preview stays below the message, dark=$dark', (
      tester,
    ) async {
      final size = Size(dark ? 320 : 960, 800);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const url = 'https://example.org/a';
      final message = ChatMessage(
        id: 'm',
        conversationId: 'room',
        sender: 'sender',
        body: url,
        timestamp: DateTime.utc(2026),
        security: const MessageSecurity.plaintext(),
        incoming: true,
        sendStatus: 0,
      );
      const chat = ChatRef(accountId: 'a', conversationId: 'room');
      final card = mergePreview(
        detectedUrl: url,
        announced: OutOfBandData.tryParse(
          url: url,
          title: 'Title',
          description: 'Description ' * 24,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            linkPreviewProvider.overrideWith(
              (ref, request) async =>
                  (manual: !request.manual, card: request.manual ? card : null),
            ),
          ],
          child: MaterialApp(
            theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.5),
                disableAnimations: true,
              ),
              child: Scaffold(
                body: MessageBubble(
                  text: message.body,
                  chatKey: chat.key,
                  message: message,
                  time: message.timestamp,
                  side: BubbleSide.incoming,
                  mine: false,
                  sendStatus: 0,
                  encMode: message.security,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LinkPreviewCard), findsNothing);
      await tester.tap(find.byIcon(Icons.link));
      await tester.pumpAndSettle();
      expect(find.text('example.org'), findsOneWidget);
      expect(find.text('Title'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(LinkPreviewCard)).dy,
        greaterThanOrEqualTo(
          tester.getBottomLeft(find.byType(LinkifiedText)).dy,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  }
}
