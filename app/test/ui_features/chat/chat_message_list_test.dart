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
import 'package:resonchat/ui_features/chat/appearance.dart';
import 'package:resonchat/ui_features/chat/chat_message_list.dart';
import 'package:resonchat/ui_features/chat/chat_scroll.dart';
import 'package:resonchat/ui_features/chat/message_bubble.dart';
import 'package:resonchat/ui_features/chat/transcript_rows.dart';

void main() {
  testWidgets('an undecryptable message is shown as a bubble without retry', (
    tester,
  ) async {
    final message = ChatMessage(
      id: 'failed-1',
      conversationId: 'peer@example.org',
      sender: 'peer@example.org',
      body: '',
      timestamp: DateTime(2026, 1, 1, 12),
      security: const MessageSecurity.failed(),
      incoming: true,
      sendStatus: MessageSendStatus.received,
    );
    final TranscriptSource source = (
      messages: <ChatMessage>[message],
      thread: null,
      history: const [],
      activities: const [],
      readAt: null,
      unreadCount: 0,
      loadingOlder: false,
    );
    final transcript = Transcript(source, [message]);
    final scroll = TranscriptScrollController(
      onManualScroll: () {},
      onOlder: () {},
    );
    addTearDown(scroll.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountSessionProvider.overrideWith((ref, _) => null)],
        child: MaterialApp(
          theme: AppThemeTokens.light(),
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
              isGroup: false,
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
    expect(find.byType(MessageBubble), findsOneWidget);
    expect(find.byType(ContactAvatar), findsOneWidget);
    expect(find.text(l10n.unableToDecrypt), findsOneWidget);
    expect(find.text(l10n.retry), findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });
}
