// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';

void main() {
  testWidgets(
    'sharing retries the active inbox, searches by account and keeps the target key',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 580);
      addTearDown(tester.view.reset);
      final hub = AccountHub(protocols: []);
      addTearDown(hub.dispose);
      final chat = Conversation(
        id: 'bob@example.org',
        conversationName: 'Bob',
        lastActivity: DateTime(2026),
        notifyMode: ChatNotifyMode.all,
        unreadCount: 0,
        unreadMentions: 0,
      );
      final rows = [
        for (final name in ['Home', 'Work'])
          AccountChat(
            account: StoredAccount(
              id: name,
              displayName: name,
              config: XmppConfig('${name.toLowerCase()}@example.org', '', null),
            ),
            chat: chat,
          ),
      ];
      var attempts = 0;
      var archiveReads = 0;
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            accountHubProvider.overrideWithValue(hub),
            chatsProvider.overrideWith(
              (_) => ++attempts == 1
                  ? Stream.error(StateError('offline'))
                  : Stream.value(rows),
            ),
            archivedChatsProvider.overrideWith((_) {
              archiveReads++;
              return Stream.value(rows);
            }),
          ],
          child: MaterialApp(
            theme: AppThemeTokens.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: Text('inbox')),
          ),
        ),
      );
      final context = tester.element(find.text('inbox'));
      final l = context.l10n;
      final result = pickTargets(context, preview: 'shared text');
      await tester.pumpAndSettle();
      expect(find.text('shared text'), findsOneWidget);
      await tester.tap(find.text(l.retry));
      await tester.pumpAndSettle();
      expect(find.text('Bob'), findsNWidgets(2));
      expect(find.text(l.shareMultiple), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' work ');
      await tester.pumpAndSettle();
      expect(find.text('Bob'), findsOneWidget);
      await tester.tap(find.text('Bob'));
      await tester.pumpAndSettle();
      expect((await result)?.single?.ref, rows.last.ref);
      expect(archiveReads, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'forwarding searches XMPP accounts and scopes Matrix to the source account',
    (tester) async {
      final hub = AccountHub(protocols: []);
      addTearDown(hub.dispose);
      final rows = [
        for (final name in ['home', 'work', 'matrix1', 'matrix2'])
          AccountChat(
            account: StoredAccount(
              id: name,
              displayName: name,
              config: name.startsWith('matrix')
                  ? MatrixConfig('@$name:example.org')
                  : XmppConfig('$name@example.org', '', null),
            ),
            chat: Conversation(
              id: name.startsWith('matrix')
                  ? '!room:example.org'
                  : 'bob@example.org',
              conversationName: 'Bob',
              lastActivity: DateTime(2026),
              notifyMode: ChatNotifyMode.all,
              unreadCount: 0,
              unreadMentions: 0,
            ),
          ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountHubProvider.overrideWithValue(hub),
            chatsProvider.overrideWith((_) => Stream.value(rows)),
          ],
          child: MaterialApp(
            theme: AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: Text('inbox')),
          ),
        ),
      );
      final context = tester.element(find.text('inbox'));
      final xmpp = pickForwardTargets(
        context,
        selectionCount: 2,
        subtitle: 'resend',
      );
      await tester.pumpAndSettle();
      expect(find.text('Bob'), findsNWidgets(2));
      expect(find.text(context.l10n.shareMultiple), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'work');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bob'));
      await tester.pumpAndSettle();
      expect((await xmpp)?.single?.ref, rows[1].ref);
      final matrix = pickForwardTargets(
        context,
        selectionCount: 1,
        subtitle: 'forward',
        matrixAccountId: 'matrix2',
      );
      await tester.pumpAndSettle();
      expect(find.text('Bob'), findsOneWidget);
      await tester.tap(find.text('Bob'));
      await tester.pumpAndSettle();
      expect((await matrix)?.single?.ref, rows.last.ref);
    },
  );

  for (final compact in [true, false]) {
    testWidgets(
      'destination and sending account stay distinct, compact=$compact',
      (tester) async {
        const account = StoredAccount(
          id: 'a',
          displayName: 'My account',
          config: XmppConfig('alice@example.org', '', null),
        );
        final hub = AccountHub(protocols: []);
        addTearDown(hub.dispose);
        final row = AccountChat(
          account: account,
          chat: Conversation(
            id: 'bob@example.org',
            conversationName: 'Bob',
            lastActivity: DateTime(2026),
            notifyMode: ChatNotifyMode.all,
            unreadCount: 0,
            unreadMentions: 0,
          ),
        );
        var tapped = false;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountHubProvider.overrideWithValue(hub),
              accountMarkersProvider.overrideWithValue({
                account.id: (
                  color: Colors.blue,
                  label: account.label,
                  userId: account.userId,
                ),
              }),
            ],
            child: MaterialApp(
              theme: compact ? AppThemeTokens.light() : AppThemeTokens.dark(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    textScaler: TextScaler.linear(compact ? 1.5 : 1),
                  ),
                  child: SizedBox(
                    width: compact ? 300 : 640,
                    child: ConversationChoice(
                      row: row,
                      onTap: () => tapped = true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('Bob'), findsOneWidget);
        expect(find.text('My account'), findsOneWidget);
        expect(
          tester.getCenter(find.text(row.chat.id)).dy,
          lessThan(tester.getCenter(find.text(account.userId)).dy),
        );
        expect(
          tester.widget<AccountDot>(find.byType(AccountDot)).accountId,
          account.id,
        );
        await tester.tap(find.text(account.userId));
        expect(tapped, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
