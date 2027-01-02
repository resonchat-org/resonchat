// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/chat/chat_translations.dart';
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

  testWidgets(
    'translated captions update only their row and keep manual results',
    (tester) async {
      const prefs = TranslationPrefs(
        engine: TranslationEngineId.libreTranslate,
        baseUrl: 'https://translate.example.org',
        apiKey: '',
        deepLPro: false,
      );
      var calls = 0;
      final translations = ChatTranslations(
        settings: Stream.value(prefs),
        choice: Future.value(ChatTranslationChoice.enabled(prefs.revision)),
        save: (_) async {},
        service: TranslationService(
          clientFactory: () => MockClient((_) async {
            calls++;
            return http.Response('{"translatedText":"hello"}', 200);
          }),
        ),
      );
      final rows = [
        for (final i in [1, 2])
          ChatMessage(
            id: '$i',
            conversationId: 'peer@example.org',
            sender: 'peer@example.org',
            body: '你好',
            incoming: true,
            security: const MessageSecurity.plaintext(),
            timestamp: DateTime(2026, 1, 1, 12, i),
            sendStatus: MessageSendStatus.received,
          ),
      ];
      await _pumpList(
        tester,
        rows,
        canViewRetracted: false,
        group: false,
        dark: false,
        width: 360,
        translations: translations,
      );
      await tester.pumpAndSettle();
      MessageBubble bubble(ChatMessage row) => tester
          .widgetList<MessageBubble>(find.byType(MessageBubble))
          .singleWhere((b) => b.message == row);
      translations.observe(
        [rows.first],
        language: 'en',
        hasTranslation: (_) => false,
      );
      await tester.pumpAndSettle();
      expect(bubble(rows.first).translation?.text, 'hello');
      expect(bubble(rows.last).translation, isNull);
      await translations.choose(const ChatTranslationChoice.disabled());
      await tester.pumpAndSettle();
      expect(bubble(rows.first).translation, isNull);
      expect(bubble(rows.first).text, '你好');
      translations.translate(rows.first, rows.first.body, 'en');
      await tester.pumpAndSettle();
      expect(bubble(rows.first).translation?.text, 'hello');
      expect(calls, 1);
    },
  );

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
        const recipient = (
          room: 'room@example.org',
          nick: 'Alice',
          identity: 'id:stable',
        );
        RoomRecipient? tapped;
        final menus = <String>[];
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
        await _pumpList(
          tester,
          messages,
          canViewRetracted: false,
          group: group,
          groupReads: private,
          dark: dark,
          width: width,
          onPrivateAvatar: (value) => tapped = value,
          onMemberMenu: menus.add,
          onMessageMenu: () => menus.add('message'),
        );

        final l10n = tester.element(find.byType(ChatMessageList)).l10n;
        final bubbles = tester.widgetList<MessageBubble>(
          find.byType(MessageBubble),
        );
        expect(bubbles, hasLength(4));
        if (group) {
          final incoming = bubbles.singleWhere((b) => b.onAvatarTap != null);
          await tester.tap(
            find.byWidget(incoming.leadingAvatar!),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          expect(menus, [private ? 'message' : 'Alice']);
          expect(tapped, isNull);
          if (private) {
            expect(
              find.text(l10n.privateMessageFrom('Alice')),
              findsNWidgets(2),
            );
            expect(find.text(l10n.privateMessageTo('Alice')), findsNWidgets(2));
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
          } else {
            expect(find.text('Alice'), findsOneWidget);
            expect(find.byType(InitialAvatar), findsOneWidget);
          }
        } else {
          expect(find.byType(ContactAvatar), findsOneWidget);
          expect(find.text('Peer'), findsOneWidget);
          final first = bubbles.singleWhere((b) => b.leadingAvatar != null);
          expect(first.senderName, 'Peer');
          expect(bubbles.where((b) => b.senderName != null), hasLength(1));
        }
        for (final bubble in bubbles) {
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

  for (final (matrix, group, dark, width) in [
    (false, false, false, 340.0),
    (false, true, true, 1100.0),
    (true, false, true, 390.0),
  ]) {
    testWidgets(
      '${matrix ? 'Matrix retains' : 'XMPP hides'} the original message action '
      '(group: $group, width: $width)',
      (tester) async {
        final sender = group ? 'room@example.org/Alice' : 'peer@example.org';
        final messages = [
          ChatMessage(
            id: 'normal',
            conversationId: 'peer@example.org',
            sender: sender,
            body: 'Visible message',
            timestamp: DateTime(2026, 1, 1, 12),
            security: const MessageSecurity.plaintext(),
            incoming: true,
            sendStatus: MessageSendStatus.received,
          ),
          ChatMessage(
            id: 'withdrawn',
            conversationId: 'peer@example.org',
            sender: sender,
            body: 'Original text',
            timestamp: DateTime(2026, 1, 1, 12, 1),
            security: const MessageSecurity.plaintext(),
            incoming: true,
            sendStatus: MessageSendStatus.received,
            retracted: true,
          ),
          if (!matrix)
            ChatMessage(
              id: 'withdrawn-file',
              conversationId: 'peer@example.org',
              sender: 'me',
              body: 'Original caption',
              mediaUrl: 'https://example.org/hidden.pdf',
              mediaName: 'hidden.pdf',
              mediaMime: 'application/pdf',
              timestamp: DateTime(2026, 1, 1, 12, 2),
              security: const MessageSecurity.plaintext(),
              incoming: false,
              sendStatus: MessageSendStatus.send,
              retracted: true,
              retractedBy: group ? 'Moderator' : '',
              retractedReason: group ? 'Off topic' : '',
            ),
        ];
        await _pumpList(
          tester,
          messages,
          canViewRetracted: matrix,
          group: group,
          dark: dark,
          width: width,
        );

        final l10n = tester.element(find.byType(ChatMessageList)).l10n;
        final bubble = tester.widget<MessageBubble>(find.byType(MessageBubble));
        expect(bubble.text, 'Visible message');
        expect(bubble.onMenu, isNotNull);
        expect(
          find.text(l10n.peerRetractedMessage(group ? 'Alice' : 'Peer')),
          findsOneWidget,
        );
        final original = find.text('Original text', findRichText: true);
        final view = find.byTooltip(l10n.viewRetractedMessage);
        expect(original, findsNothing);
        if (matrix) {
          expect(view, findsOneWidget);
          await tester.tap(view);
          await tester.pumpAndSettle();
          expect(original, findsOneWidget);
          return;
        }

        expect(
          find.text(
            group
                ? l10n.retractionWithReason(
                    l10n.peerRetractedYours('Moderator'),
                    'Off topic',
                  )
                : l10n.youRetractedMessage,
          ),
          findsOneWidget,
        );
        expect(view, findsNothing);
        expect(find.byIcon(Icons.visibility_outlined), findsNothing);
        expect(find.text('Original caption', findRichText: true), findsNothing);
        expect(find.text('hidden.pdf', findRichText: true), findsNothing);
        expect(find.text(l10n.tapToDownload), findsNothing);
      },
    );
  }

  group('loaded reply previews', () {
    const peer = 'peer@example.org';
    const room = 'room@example.org';
    const alice = (room: room, nick: 'Alice', identity: 'id:a');
    const other = (room: room, nick: 'Alice', identity: 'id:b');

    ChatMessage target({
      String id = '1',
      String eventId = 'original',
      String serverId = 'server',
      String conversation = peer,
      RoomRecipient? recipient,
      bool retracted = true,
    }) => ChatMessage(
      id: id,
      eventId: eventId,
      serverId: serverId,
      conversationId: conversation,
      privateRecipient: recipient,
      publicRoomMessage: conversation == room && recipient == null,
      sender: conversation == room ? '$room/Alice' : peer,
      body: 'Target body',
      timestamp: DateTime(2026, 1, 1, 12),
      security: const MessageSecurity.plaintext(),
      incoming: true,
      sendStatus: MessageSendStatus.received,
      retracted: retracted,
    );

    ChatMessage reply({
      String id = '3',
      String replyTo = 'original',
      String body = 'Answer',
      String stored = 'Saved quote',
      String conversation = peer,
      RoomRecipient? recipient,
    }) => ChatMessage(
      id: id,
      eventId: 'reply-$id',
      conversationId: conversation,
      privateRecipient: recipient,
      publicRoomMessage: conversation == room && recipient == null,
      sender: 'me',
      body: body,
      replyTo: replyTo,
      replyBody: stored,
      replyAuthor: 'Saved author',
      timestamp: DateTime(2026, 1, 1, 12, 1),
      security: const MessageSecurity.plaintext(),
      incoming: false,
      sendStatus: MessageSendStatus.send,
    );

    Future<void> show(
      WidgetTester tester,
      List<ChatMessage> visible,
      List<ChatMessage> targets, {
      bool matrix = false,
      ValueChanged<String>? onReplyTap,
    }) => _pumpList(
      tester,
      visible,
      loadedMessages: [...targets, ...visible],
      canViewRetracted: matrix,
      group: visible.first.conversationId == room,
      dark: false,
      width: 390,
      onReplyTap: onReplyTap,
    );

    MessageBubble bubble(WidgetTester tester) =>
        tester.widget<MessageBubble>(find.byType(MessageBubble));

    testWidgets(
      'XMPP hides embedded and saved quotes when the source changes',
      (tester) async {
        final replies = [
          reply(body: '> Embedded quote\n\nAnswer'),
          reply(id: '4', replyTo: 'server', body: 'Another answer'),
        ];
        await show(tester, replies, [target(retracted: false)]);
        final list = find.byType(ChatMessageList);
        final state = tester.state(list);
        expect(find.text('Embedded quote', findRichText: true), findsOneWidget);
        expect(find.text('Saved quote', findRichText: true), findsOneWidget);

        // The visible thread is identical: only the full snapshot changed.
        final taps = <String>[];
        await show(tester, replies, [target()], onReplyTap: taps.add);
        expect(tester.state(list), same(state));
        final placeholder = tester.element(list).l10n.previewRetracted;
        final bubbles = tester.widgetList<MessageBubble>(
          find.byType(MessageBubble),
        );
        expect(
          bubbles.map((b) => b.text),
          unorderedEquals(['Answer', 'Another answer']),
        );
        for (final b in bubbles) {
          expect(b.replyBody, placeholder);
          expect(b.replyAuthor, isEmpty);
          b.onReplyTap!();
        }
        expect(taps, unorderedEquals(['original', 'server']));
        final hidden = RegExp(
          'Embedded quote|Saved quote|Saved author|Target body',
        );
        expect(find.textContaining(hidden, findRichText: true), findsNothing);
        expect(find.bySemanticsLabel(hidden), findsNothing);
      },
    );

    testWidgets('XMPP resolves aliases only for one loaded local row', (
      tester,
    ) async {
      final replies = [reply()];
      await show(tester, replies, [
        target(serverId: 'original'),
        target(eventId: 'different', serverId: 'original'),
      ]);
      final l10n = tester.element(find.byType(ChatMessageList)).l10n;
      expect(bubble(tester).replyBody, l10n.previewRetracted);

      final collision = target(
        id: '2',
        eventId: 'second',
        serverId: 'original',
        retracted: false,
      );
      for (final targets in <List<ChatMessage>>[
        [],
        [target(conversation: 'elsewhere@example.org')],
        [target(), collision],
        [collision, target(), target()],
        [target(id: ''), target(id: '')],
        [target(id: 'temporary'), target(id: 'temporary')],
        [target(id: '0x1'), target(id: '0x1')],
      ]) {
        await show(tester, replies, targets);
        expect(bubble(tester).replyBody, 'Saved quote');
        expect(bubble(tester).replyAuthor, 'Saved author');
      }
      await show(tester, [reply(stored: '')], [target(), collision]);
      expect(bubble(tester).replyBody, isEmpty);
    });

    testWidgets('XMPP keeps the public room and verified PM routes separate', (
      tester,
    ) async {
      const wrongRoom = (
        room: 'other@example.org',
        nick: 'Alice',
        identity: 'id:a',
      );
      const unverified = (room: room, nick: 'Alice', identity: '');
      for (final (route, to, from, hidden) in [
        ('public', null, null, true),
        ('same PM', alice, alice, true),
        ('public to PM', null, alice, false),
        ('PM to public', alice, null, false),
        ('same nick, different identity', other, alice, false),
        ('wrong room', wrongRoom, wrongRoom, false),
        ('unverified PM', unverified, unverified, false),
      ]) {
        await show(
          tester,
          [reply(conversation: room, recipient: to)],
          [target(conversation: room, recipient: from)],
        );
        final l10n = tester.element(find.byType(ChatMessageList)).l10n;
        expect(
          bubble(tester).replyBody,
          hidden ? l10n.previewRetracted : 'Saved quote',
          reason: route,
        );
      }

      // Neither a public row nor a different PM can shadow Alice's target.
      await show(
        tester,
        [reply(conversation: room, recipient: alice)],
        [
          target(conversation: room, recipient: alice),
          target(id: '2', conversation: room, retracted: false),
          target(
            id: '4',
            conversation: room,
            recipient: other,
            retracted: false,
          ),
        ],
      );
      final l10n = tester.element(find.byType(ChatMessageList)).l10n;
      expect(bubble(tester).replyBody, l10n.previewRetracted);
    });

    testWidgets('ordinary XMPP and Matrix quotes keep their existing sources', (
      tester,
    ) async {
      await show(tester, [reply(stored: '')], [target(retracted: false)]);
      expect(bubble(tester).replyBody, 'Target body');
      await show(
        tester,
        [reply(body: '» Embedded quote\nAnswer')],
        [target()],
        matrix: true,
      );
      expect(bubble(tester).replyBody, 'Embedded quote');
      expect(bubble(tester).text, 'Answer');
      await show(tester, [reply()], [target()], matrix: true);
      expect(bubble(tester).replyBody, 'Saved quote');
    });
  });
}

Future<void> _pumpList(
  WidgetTester tester,
  List<ChatMessage> messages, {
  required bool canViewRetracted,
  required bool group,
  required bool dark,
  required double width,
  ChatTranslations? translations,
  List<ChatMessage>? loadedMessages,
  ValueChanged<String>? onReplyTap,
  bool groupReads = false,
  ValueChanged<RoomRecipient>? onPrivateAvatar,
  ValueChanged<String>? onMemberMenu,
  VoidCallback? onMessageMenu,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final TranscriptSource source = (
    messages: loadedMessages ?? messages,
    thread: loadedMessages == null ? null : 'locked',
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
      overrides: [
        accountSessionProvider.overrideWith((ref, _) => null),
        chatTranslationsProvider.overrideWith(
          (_, _) =>
              translations ??
              ChatTranslations(
                settings: const Stream.empty(),
                choice: Future.value(const ChatTranslationChoice.disabled()),
                save: (_) async {},
                service: translationService,
              ),
        ),
      ],
      child: MaterialApp(
        theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ChatMessageList(
            chatKey: ChatRef(
              accountId: 'account',
              conversationId: messages.first.conversationId,
            ).key,
            canViewRetracted: canViewRetracted,
            transcript: transcript,
            scroll: scroll,
            onReact: (_, _) {},
            onMenu: (_, _, _, {pointer}) {},
            onSecondaryMenu: onMessageMenu == null
                ? null
                : (_, _, _, _) => onMessageMenu(),
            onToggleSelected: (_) {},
            onMentionNick: (_) {},
            onOccupantAvatarLongPress: (_, nick) => onMemberMenu?.call(nick),
            onPrivateAvatar: onPrivateAvatar,
            selectionMode: false,
            selectedIds: const [],
            unreadDividerKey: GlobalKey(),
            focusMessageAnchor: null,
            focusMessageKey: GlobalKey(),
            onReplyTap: onReplyTap ?? (_) {},
            onForwardTap: (_, _) {},
            isGroup: group,
            groupReads: groupReads,
            room: null,
            highlightNicks: const [],
            peerName: 'Peer',
            selfNick: '',
          ),
        ),
      ),
    ),
  );
}
