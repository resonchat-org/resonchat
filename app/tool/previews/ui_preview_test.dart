// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Render samples to build/ui-previews/ without a committed golden baseline.
// flutter test --update-goldens tool/previews/ui_preview_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chats/unread.dart';

void main() {
  final output = Directory('build/ui-previews').absolute;
  setUpAll(() => output.createSync(recursive: true));

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets('render $mode bubbles', (tester) async {
      tester.view.physicalSize = Size(420, dark ? 260 : 620);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                DateSeparator(date: DateTime(2026, 10, 2)),
                MessageBubble(
                  text: dark
                      ? 'Dark theme check.'
                      : 'Hey, are we still on for tonight?',
                  time: DateTime(2026, 10, 2, 19, 4),
                  side: BubbleSide.incoming,
                  senderName: 'Alice',
                ),
                MessageBubble(
                  text: dark
                      ? 'Looks right.'
                      : 'Yes. I finished the PQ handshake.',
                  time: DateTime(2026, 10, 2, 19, 6),
                  side: BubbleSide.outgoing,
                  sendStatus: MessageSendStatus.sendReceived,
                ),
                if (!dark) ...[
                  MessageBubble(
                    text: 'Sent.',
                    time: DateTime(2026, 10, 2, 19, 6),
                    side: BubbleSide.outgoing,
                    sendStatus: MessageSendStatus.send,
                  ),
                  MessageBubble(
                    text: 'Mirrored from my laptop.',
                    time: DateTime(2026, 10, 2, 19, 7),
                    side: BubbleSide.outgoing,
                    sendStatus: MessageSendStatus.sendReceived,
                  ),
                  const UnreadDivider(),
                  MessageBubble(
                    text: 'That one could not be decrypted.',
                    time: DateTime(2026, 10, 2, 19, 8),
                    side: BubbleSide.incoming,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(output.uri.resolve('bubbles_$mode.png')),
      );
    });
  }
}
