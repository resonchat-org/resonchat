// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/actions/pinned_sheet.dart';
import 'package:resonchat/ui_features/chat/layout/chat_banners.dart';

void main() {
  const room = 'room@example.org';
  final key = ChatRef(accountId: 'account', conversationId: room).key;
  const alice = (room: room, nick: 'Alice', identity: 'id:a');
  const other = (room: room, nick: 'Alice', identity: 'id:b');
  const raw = '> hidden.pdf\n> Hidden text\n\nMy answer';

  ChatMessage row({
    String id = '1',
    String event = 'reply',
    String server = '',
    String body = raw,
    String replyTo = 'original',
    String forward = '',
    String file = '',
    RoomRecipient? recipient = alice,
    bool retracted = false,
  }) => ChatMessage(
    id: id,
    eventId: event,
    serverId: server,
    conversationId: room,
    privateRecipient: recipient,
    publicRoomMessage: recipient == null,
    sender: 'Alice',
    body: body,
    replyTo: replyTo,
    forwardBody: forward,
    mediaName: file,
    timestamp: DateTime(2026),
    security: const MessageSecurity.plaintext(),
    incoming: true,
    sendStatus: 0,
    retracted: retracted,
  );

  ChatMessage source({
    bool retracted = true,
    RoomRecipient? recipient = alice,
  }) => row(
    id: '2',
    event: 'source',
    server: 'original',
    body: 'Hidden text',
    file: 'hidden.pdf',
    replyTo: '',
    retracted: retracted,
    recipient: recipient,
  );

  for (final matrix in [false, true]) {
    testWidgets(
      'live pinned replies and unpin (${matrix ? 'Matrix' : 'XMPP'})',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = matrix
            ? const Size(1100, 800)
            : const Size(390, 844);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final messages = StreamController<List<ChatMessage>>();
        final pins = StreamController<List<String>>();
        addTearDown(messages.close);
        addTearDown(pins.close);
        String? unpinned;
        String? selected;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              messagesProvider.overrideWith((ref, chat) => messages.stream),
              pinnedIdsProvider.overrideWith((ref, chat) => pins.stream),
            ],
            child: MaterialApp(
              theme: matrix ? AppThemeTokens.dark() : AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (context) => PinnedMessageBanner(
                    chatKey: key,
                    isMatrix: matrix,
                    isGroup: true,
                    glass: !matrix,
                    onTap: () async {
                      selected = await showAdaptiveForm<String>(
                        context: context,
                        size: FormSize.large,
                        builder: (_) => PinnedSheet(
                          chatJid: key,
                          isMatrix: matrix,
                          isGroup: true,
                          onUnpin: (id) async {
                            unpinned = id;
                            pins.add([]);
                          },
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        final reply = row();
        Future<void> show(List<ChatMessage> snapshot) async {
          messages.add(snapshot);
          await tester.pumpAndSettle();
        }

        final banner = find.byType(PinnedMessageBanner);
        final sheet = find.byType(PinnedSheet);
        Finder within(Finder parent, String value) =>
            find.descendant(of: parent, matching: find.text(value));
        void expectBoth(String text) {
          expect(within(banner, text), findsOneWidget);
          expect(within(sheet, text), findsOneWidget);
        }

        void expectAccessibleAnswer() {
          expect(find.semantics.byLabel(RegExp('My answer')), findsAtLeast(1));
          expect(
            find.semantics.byLabel(RegExp(r'hidden\.pdf|Hidden text')),
            findsNothing,
          );
        }

        pins.add(['reply']);
        await show([source(retracted: false), reply]);
        await tester.tap(within(banner, raw));
        await tester.pumpAndSettle();
        expectBoth(raw);

        // Only the source changes while the pinned reply and sheet stay put.
        await show([source(), reply]);
        expectBoth(matrix ? raw : 'My answer');
        if (!matrix) {
          expect(find.textContaining('Hidden text'), findsNothing);
          expect(find.textContaining('hidden.pdf'), findsNothing);
          // Check the active semantics tree, not the inactive route behind the modal.
          expectAccessibleAnswer();
          await show([source(), row(body: '» hidden.pdf', file: 'own.pdf')]);
          expectBoth('own.pdf');
          await show([source(), row(body: '> Hidden text')]);
          expectBoth(tester.element(sheet).l10n.previewRetracted);
          for (final snapshot in [
            [reply],
            [source(recipient: other), reply],
            [source(recipient: null), reply],
            [source(), row(id: '3', event: 'original', replyTo: ''), reply],
            [source(), row(replyTo: '')],
            [source(), row(forward: 'Forwarded text')],
          ]) {
            await show(snapshot);
            expectBoth(raw);
          }
          await show([source(), reply]);
          expectBoth('My answer');
        }

        final title = matrix ? raw : 'My answer';
        await tester.tap(within(sheet, title));
        await tester.pumpAndSettle();
        expect(selected, 'reply');
        if (!matrix) expectAccessibleAnswer();
        await tester.tap(within(banner, title));
        await tester.pumpAndSettle();
        final l = tester.element(sheet).l10n;
        await tester.tap(find.byTooltip(l.unpin));
        await tester.pumpAndSettle();
        expect(unpinned, 'reply');
        expect(find.text(l.noPinnedMessages), findsOneWidget);
        expect(within(banner, title), findsNothing);
      },
    );
  }
}
