// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/message_details.dart';

void main() {
  testWidgets(
    'security belongs to the header and each event has one compact row',
    (tester) async {
      final sent = DateTime(2026, 1, 1, 10);
      final at = sent.add(const Duration(seconds: 3));
      for (final dark in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
                child: SizedBox(
                  width: dark ? 520 : 280,
                  child: MessageDetails(
                    message: ChatMessage(
                      id: '1',
                      conversationId: 'a',
                      sender: 'me',
                      body: 'new',
                      timestamp: sent,
                      security: const MessageSecurity.encrypted(
                        EncryptionScheme.omemo,
                      ),
                      incoming: false,
                      sendStatus: MessageSendStatus.send,
                      editedAt: at,
                    ),
                    events: [
                      (
                        kind: 'status',
                        value: '${MessageSendStatus.send}',
                        at: at,
                      ),
                      (kind: 'edit', value: 'old\ntext', at: sent),
                      (kind: 'status', value: 'invalid', at: sent),
                      (kind: 'future', value: 'unknown', at: sent),
                      (
                        kind: 'read',
                        value: 'A very long participant name',
                        at: sent.add(const Duration(days: 1)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byIcon(Icons.lock_outline)),
          const Size.square(13),
        );
        expect(find.text('A very long participant name'), findsOneWidget);
        expect(
          find.text(
            tester.element(find.byType(MessageDetails)).l10n.deliveryRead,
          ),
          findsOneWidget,
        );
        expect(find.text('Sent'), findsOneWidget);
        expect(find.text('2026-01-02 10:00:00'), findsOneWidget);
        expect(find.text('invalid'), findsNothing);
        expect(find.byType(ListTile), findsNothing);
        expect(tester.widget<Text>(find.text('old text')).maxLines, 1);
        expect(
          tester.getCenter(find.text('Sent')).dy,
          closeTo(tester.getCenter(find.text('10:00:03').first).dy, 1),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
}
