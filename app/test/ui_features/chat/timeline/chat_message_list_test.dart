// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_message_list.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_scroll.dart';
import 'package:resonchat/ui_features/chat/timeline/transcript_rows.dart';

void main() {
  setUp(() async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    await savePreviewMaxFileSize(0);
  });
  for (final (group, private, dark, width) in [
    (true, true, false, 340.0),
    (true, true, true, 340.0),
    (true, true, false, 1100.0),
    (true, true, true, 1100.0),
    (false, false, false, 1100.0),
    (true, false, true, 390.0),
  ]) {
    testWidgets(
      'sender details, PM labels and undecryptable actions (group: $group, PM: $private, dark: $dark, width: $width)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 900);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        const recipient = (
          room: 'room@example.org',
          nick: 'Alice',
          identity: 'id:stable',
        );
        RoomRecipient? tapped;
        final messages = [
          for (int i = 0; i < 4; i++)
            ChatMessage(
              id: 'message-$i',
              conversationId: 'peer@example.org',
              sender: private && i >= 2
                  ? 'me'
                  : group
                  ? 'room@example.org/Alice'
                  : 'peer@example.org',
              privateRecipient: private ? recipient : null,
              mediaUrl: private && i == 2 ? 'https://example.org/file.txt' : '',
              mediaName: private && i == 2 ? 'file.txt' : '',
              mediaMime: private && i == 2 ? 'text/plain' : '',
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
              incoming: !private || i < 2,
              sendStatus: private && i >= 2
                  ? MessageSendStatus.send
                  : MessageSendStatus.received,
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
              theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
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
                  onPrivateAvatar: (value) => tapped = value,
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
                  groupReads: private,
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
        if (private) {
          expect(find.text(l10n.privateMessageFrom('Alice')), findsNWidgets(2));
          expect(find.text(l10n.privateMessageTo('Alice')), findsNWidgets(2));
          final bubbles = tester.widgetList<MessageBubble>(
            find.byType(MessageBubble),
          );
          final incoming = bubbles.singleWhere((b) => b.onAvatarTap != null);
          incoming.onAvatarTap!();
          expect(tapped, recipient);
          tapped = null;
          incoming.onAvatarLongPress!(
            tester.element(find.byType(ChatMessageList)),
          );
          expect(tapped, recipient);
          for (final bubble in bubbles) {
            expect(bubble.onReact, isNull);
            expect(bubble.readFraction, isNull);
          }
        } else if (group) {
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
