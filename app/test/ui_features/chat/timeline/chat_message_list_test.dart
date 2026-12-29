// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_message_list.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_scroll.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_rows.dart';

void main() {
  for (final group in [false, true]) {
    testWidgets(
      'normal and undecryptable bubbles share sender details without actions (group: $group)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(group ? 390 : 1100, 900);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final messages = [
          for (int i = 0; i < 4; i++)
            ChatMessage(
              id: 'message-$i',
              conversationId: 'peer@example.org',
              sender: group ? 'room@example.org/Alice' : 'peer@example.org',
              body: i.isEven ? 'Text' : '',
              timestamp: DateTime(2026, 1, 1, 12, i),
              security: i.isEven
                  ? const MessageSecurity.plaintext()
                  : MessageSecurity.failed(
                      i == 1
                          ? EncryptionScheme.megolm
                          : group
                          ? EncryptionScheme.pqOmemo
                          : EncryptionScheme.omemo,
                    ),
              incoming: true,
              sendStatus: MessageSendStatus.received,
            ),
        ];
        final TranscriptSource source = (
          messages: messages,
          thread: null,
          history: const [],
          activities: const [],
          readAt: null,
          unreadCount: 0,
          loadingOlder: false,
        );
        final transcript = Transcript(source, messages);
        final scroll = TranscriptScrollController(
          onManualScroll: () {},
          onOlder: () {},
        );
        addTearDown(scroll.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [accountSessionProvider.overrideWith((ref, _) => null)],
            child: MaterialApp(
              theme: group ? AppThemeTokens.dark() : AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: ChatMessageList(
                  chatKey: ChatRef(
                    accountId: 'account',
                    conversationId: 'peer@example.org',
                  ).key,
                  transcript: transcript,
                  scroll: scroll,
                  onReact: (_, _) {},
                  onMenu: (_, _, _, {pointer}) {},
                  onToggleSelected: (_) {},
                  onMentionNick: (_) {},
                  onOccupantAvatarLongPress: (_, _) {},
                  selectionMode: false,
                  selectedIds: const [],
                  translations: const {},
                  translatingIds: const {},
                  unreadDividerKey: GlobalKey(),
                  focusMessageAnchor: null,
                  focusMessageKey: GlobalKey(),
                  onReplyTap: (_) {},
                  onForwardTap: (_, _) {},
                  bubbleStyle: BubbleStyle.rounded,
                  isGroup: group,
                  groupReads: false,
                  room: null,
                  highlightNicks: const [],
                  peerName: 'Peer',
                  selfNick: '',
                ),
              ),
            ),
          ),
        );

        final l10n = tester.element(find.byType(ChatMessageList)).l10n;
        expect(find.byType(MessageBubble), findsNWidgets(4));
        if (group) {
          expect(find.text('Alice'), findsOneWidget);
          expect(find.byType(InitialAvatar), findsOneWidget);
        } else {
          expect(find.byType(ContactAvatar), findsOneWidget);
        }
        for (final bubble in tester.widgetList<MessageBubble>(
          find.byType(MessageBubble),
        )) {
          if (!bubble.encMode.decryptionFailed) continue;
          expect(bubble.onMenu, isNull);
          expect(bubble.onSecondaryMenu, isNull);
          expect(bubble.onLongSelect, isNull);
          expect(bubble.onSwipeReply, isNull);
        }
        expect(find.text(l10n.unableToDecrypt), findsNWidgets(2));
        expect(find.byIcon(Icons.error_outline), findsNWidgets(2));
        expect(find.text('OLM'), findsOneWidget);
        expect(find.text(group ? 'PQ' : 'OM'), findsOneWidget);
        expect(find.text(l10n.retry), findsNothing);
        expect(find.byType(TextButton), findsNothing);
      },
    );
  }
}
