// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/chat/layout/desktop_chat.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_transcript.dart';
import 'package:resonchat/ui_features/chats/history_calendar.dart';
import 'package:resonchat/ui_features/chats/search.dart';
import 'package:resonchat/ui_features/room/member_list.dart';

class _SearchHub extends AccountHub {
  _SearchHub() : super(protocols: []);

  @override
  List<StoredAccount> get accounts => const [
    StoredAccount(
      id: 'a',
      config: XmppConfig('alice@example.org', '', null),
      displayName: 'Alice',
    ),
    StoredAccount(
      id: 'b',
      config: XmppConfig('bob@example.org', '', null),
      displayName: 'Bob',
    ),
  ];
}

void main() {
  testWidgets('page feedback follows the topic when members resize or close', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: NoticePane.withOutlet(
              child: DesktopChatColumns(
                chat: const ChatRef(accountId: 'one', conversationId: 'A'),
                members: const Text('members'),
                conversation: (toggle) => Column(
                  children: [
                    SizedBox(height: 52, child: toggle),
                    Expanded(
                      child: ChatTranscript(
                        chatKey: 'A',
                        messages: AsyncError('offline', StackTrace.empty),
                        resolve: (_) => throw UnimplementedError(),
                        listBuilder: (_, _, _) => throw UnimplementedError(),
                        topic: const Text('topic'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    AppNotice.of(tester.element(find.byType(DesktopChatColumns)))
        .info('copied');
    await tester.pumpAndSettle();
    final card = find
        .ancestor(of: find.text('copied'), matching: find.byType(Material))
        .first;
    void checkPosition() {
      final bounds = tester.getRect(card);
      final topic = tester.getRect(find.text('topic'));
      expect(bounds.top, topic.top);
      expect(bounds.center.dx, closeTo(topic.center.dx, .01));
      expect(bounds.right, lessThan(topic.right));
      expect(bounds.height, lessThanOrEqualTo(36));
    }

    checkPosition();
    await tester.drag(
      find.byKey(const ValueKey('members-divider')),
      const Offset(-72, 0),
    );
    await tester.pumpAndSettle();
    checkPosition();
    expect(
      tester.getCenter(find.byIcon(Icons.group_outlined)).dx,
      lessThan(tester.getCenter(find.byIcon(Icons.chevron_right)).dx),
    );
    for (final icon in [Icons.group_outlined, Icons.chevron_right]) {
      expect(tester.getSize(find.byIcon(icon)), const Size.square(24));
    }
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('members'), findsNothing);
    expect(
      tester.getCenter(find.byIcon(Icons.group_outlined)).dx,
      lessThan(tester.getCenter(find.byIcon(Icons.chevron_left)).dx),
    );
    checkPosition();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('copied'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'member panel uses the remaining workspace and preserves the composer',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1160, 640);
      addTearDown(tester.view.reset);
      const chats = ValueKey('chats');
      const draft = ValueKey('composer');
      const panel = ValueKey('members');
      var invites = 0;
      Widget app({
        bool canInvite = false,
        bool group = true,
        String chat = 'A',
        String account = 'one',
      }) => ProviderScope(
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: TwoColumnLayout(
              resizable: true,
              list: const SizedBox.expand(key: chats),
              detail: DesktopChatColumns(
                key: ValueKey((account, chat)),
                chat: ChatRef(accountId: account, conversationId: chat),
                conversation: (toggle) => Column(
                  children: [
                    SizedBox(height: 52, child: toggle),
                    const TextField(key: draft),
                  ],
                ),
                invite: canInvite
                    ? (_) async {
                        invites++;
                      }
                    : null,
                members: group ? const SizedBox.expand(key: panel) : null,
              ),
            ),
          ),
        ),
      );
      void checkComposerEdges() {
        final composer = tester.getRect(find.byKey(draft));
        final end = find.byKey(panel).evaluate().isEmpty
            ? tester.getRect(find.byType(TwoColumnLayout)).right
            : tester.getRect(find.byKey(panel)).left;
        expect(composer.left, tester.getRect(find.byKey(chats)).right);
        expect(composer.right, closeTo(end, .01));
      }

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      checkComposerEdges();
      final button = find.byIcon(Icons.person_add_outlined);
      expect(button, findsNothing);
      await tester.pumpWidget(app(canInvite: true));
      await tester.pumpAndSettle();
      await tester.tap(button);
      expect(invites, 1);
      await tester.enterText(find.byKey(draft), 'draft');
      expect(
        tester.getSize(find.byKey(panel)).width,
        inInclusiveRange(228, 292),
      );
      expect(
        tester.getSize(find.byKey(draft)).width,
        greaterThanOrEqualTo(480),
      );
      expect(find.text('draft'), findsOneWidget);
      final right = find.byKey(const ValueKey('members-divider'));
      final originalWidth = tester.getSize(find.byKey(panel)).width;
      await tester.drag(right, const Offset(-60, 0));
      await tester.pumpAndSettle();
      final resized = tester.getSize(find.byKey(panel)).width;
      expect(resized, greaterThan(originalWidth));
      checkComposerEdges();
      expect(
        tester.getSize(find.byKey(draft)).width,
        greaterThanOrEqualTo(480),
      );
      final divider = find.byKey(const ValueKey('workspace-divider'));
      await tester.drag(divider, const Offset(180, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      checkComposerEdges();
      expect(button, findsNothing);
      await tester.drag(divider, const Offset(-180, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      tester.view.physicalSize = const Size(900, 600);
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      tester.view.physicalSize = const Size(1160, 640);
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      expect(find.text('draft'), findsOneWidget);
      expect(tester.getSize(find.byKey(panel)).width, resized);
      await tester.tap(right);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(right);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(panel)).width, originalWidth);
      await tester.pumpWidget(app(group: false));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      checkComposerEdges();
      expect(find.byIcon(Icons.chevron_left), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      tester.view.physicalSize = const Size(900, 600);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1160, 640);
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      await tester.drag(right, const Offset(-60, 0));
      await tester.pumpAndSettle();
      final customWidth = tester.getSize(find.byKey(panel)).width;
      expect(customWidth, greaterThan(originalWidth));
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      await tester.pumpWidget(app(chat: 'B'));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      expect(tester.getSize(find.byKey(panel)).width, originalWidth);
      await tester.pumpWidget(app(account: 'two'));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsNothing);
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(panel)).width, customWidth);
      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pumpAndSettle();
      // A new root scope represents an app restart.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);
      expect(tester.getSize(find.byKey(panel)).width, originalWidth);
    },
  );

  testWidgets('filter stays live as members join and leave', (tester) async {
    String? selected;
    Widget app(List<String> names) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SizedBox(
          width: 228,
          child: MemberList<String>(
            groups: {
              'Admins': [names.first],
              'Participants': names.skip(1).toList(),
            },
            matches: (member, query) => member.toLowerCase().contains(query),
            tile: (context, member) =>
                ListTile(title: Text(member), onTap: () => selected = member),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(['Alice', 'Bob']));
    await tester.enterText(find.byType(TextField), ' AL ');
    await tester.pump();
    expect(find.text('Bob'), findsNothing);
    expect(find.text('Admins (1)'), findsOneWidget);
    expect(find.text('Participants (1)'), findsNothing);
    await tester.pumpWidget(app(['Alex', 'Bob']));
    expect(find.text('Alice'), findsNothing);
    expect(find.text('Bob'), findsNothing);
    await tester.tap(find.text('Alex'));
    expect(selected, 'Alex');
    await tester.tap(find.byIcon(Icons.clear));
    await tester.pump();
    expect(find.text('Bob'), findsOneWidget);
  });

  testWidgets(
    'Ctrl+F opens scoped search without resizing the chat or losing the draft',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 600);
      addTearDown(tester.view.reset);
      final input = FocusNode();
      addTearDown(input.dispose);
      final prefs = GlobalDatabase(NativeDatabase.memory());
      installGlobalDatabase(prefs);
      addTearDown(prefs.close);
      final hub = _SearchHub();
      addTearDown(hub.dispose);
      const draft = ValueKey('draft');
      const chat = ChatRef(accountId: 'a', conversationId: 'peer');
      final queries = <HistoryQuery>[];
      SearchHit? selected;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            accountHubProvider.overrideWithValue(hub),
            conversationProvider.overrideWith((ref, key) => null),
            chatsProvider.overrideWith((ref) => Stream.value([])),
            historySearchProvider.overrideWith((ref, q) {
              queries.add(q);
              return Stream.value([
                MessageMatch(
                  ref: chat,
                  anchor: 'm1',
                  body: 'found',
                  timestamp: DateTime(2026, 1, 14, 22).toUtc(),
                  incoming: true,
                ),
                MessageMatch(
                  ref: chat,
                  anchor: 'm2',
                  body: 'older',
                  timestamp: DateTime(2026, 1, 10).toUtc(),
                  incoming: true,
                ),
              ]);
            }),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) =>
                ShellOverlay(child: DesktopWindows(child: child!)),
            home: Builder(
              builder: (context) => Scaffold(
                body: DesktopChatFrame(
                  onSearch: () async {
                    selected = await AppNavigator.of(context)
                        .openSearch(chatJid: chat.key);
                  },
                  onFocusInput: input.requestFocus,
                  child: TextField(key: draft, focusNode: input),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> shortcut(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byKey(draft), 'draft');
      await shortcut(LogicalKeyboardKey.keyF);
      expect(tester.getSize(find.byKey(draft)).width, 900);
      expect(find.byType(Dialog), findsOneWidget);
      expect(queries, isEmpty);
      final field = find.descendant(
        of: find.byType(SearchPage),
        matching: find.byType(TextField),
      );
      final date = tester.element(field).l10n.filterDate;
      final chipDate = find.widgetWithText(InputChip, date);
      await tester.ensureVisible(chipDate);
      await tester.tap(chipDate);
      await tester.pumpAndSettle();
      expect(queries.single.needle, isEmpty);
      expect(queries.single.filter.allMatches, isTrue);
      expect(find.byType(HistoryCalendar), findsOneWidget);
      final calendar = tester.widget<HistoryCalendar>(
        find.byType(HistoryCalendar),
      );
      expect(calendar.counts, {
        DateTime(2026, 1, 14): 1,
        DateTime(2026, 1, 10): 1,
      });
      await tester.tap(find.text('10'));
      await tester.pumpAndSettle();
      expect(queries, hasLength(1));
      expect(selected, isNull);
      expect(find.text('older'), findsNothing);
      final labels = tester.element(field).l10n;
      await tester.tap(find.text(labels.done));
      await tester.pumpAndSettle();
      expect(find.byType(HistoryCalendar), findsNothing);
      expect(find.text('older'), findsOneWidget);
      expect(find.text('found'), findsNothing);
      final material = MaterialLocalizations.of(tester.element(field));
      final dayChip = find.widgetWithText(
        InputChip,
        material.formatCompactDate(DateTime(2026, 1, 10)),
      );
      await tester.tap(dayChip);
      await tester.pumpAndSettle();
      expect(
        tester.widget<HistoryCalendar>(find.byType(HistoryCalendar)).selected,
        {DateTime(2026, 1, 10)},
      );
      await tester.tap(find.text('14'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(labels.cancel));
      await tester.pumpAndSettle();
      expect(queries, hasLength(1));
      expect(find.byType(HistoryCalendar), findsNothing);
      expect(find.text('found'), findsNothing);
      expect(
        find.text(material.formatFullDate(DateTime(2026, 1, 10))),
        findsOneWidget,
      );
      expect(find.text(tester.element(field).l10n.reset), findsOneWidget);
      tester.widget<InputChip>(dayChip).onDeleted!();
      await tester.pumpAndSettle();
      await tester.enterText(field, 'search');
      await tester.pump(const Duration(milliseconds: 300));
      tester.view.physicalSize = const Size(540, 600);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(draft)).width, 540);
      expect(find.text('search'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('found')).dy,
        lessThan(tester.getTopLeft(find.text('older')).dy),
      );
      expect(queries.last.key, chat.key);
      final chip = find.widgetWithText(
        InputChip,
        tester.element(field).l10n.searchInChat,
      );
      expect(tester.widget<InputChip>(chip).avatar, isNull);
      tester.widget<InputChip>(chip).onDeleted!();
      await tester.pumpAndSettle();
      expect(queries.last.key, isNull);
      expect(queries.last.needle, 'search');
      expect(find.byIcon(Icons.calendar_month), findsNothing);
      final l = tester.element(field).l10n;
      await tester.tap(find.widgetWithText(InputChip, l.account));
      await tester.pumpAndSettle();
      expect(find.text('Alice · alice@example.org'), findsNothing);
      await tester.tap(find.text('alice@example.org'));
      await tester.pumpAndSettle();
      expect(queries.last.account, 'a');
      final accountChip = find.widgetWithText(InputChip, 'Alice');
      expect(
        (tester.widget<InputChip>(accountChip).avatar! as AccountDot).accountId,
        'a',
      );
      await tester.tap(accountChip);
      await tester.pumpAndSettle();
      await tester.tap(find.text('bob@example.org'));
      await tester.pumpAndSettle();
      expect(queries.last.account, 'b');
      await tester.tap(find.text(l.filterType));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.images));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(l.reset));
      await tester.tap(find.text(l.reset));
      await tester.pumpAndSettle();
      expect(queries.last.account, isNull);
      expect(queries.last.needle, 'search');
      await tester.tap(find.text('found'));
      await tester.pumpAndSettle();
      expect(selected?.messageAnchor, 'm1');
      expect(find.byType(SearchPage), findsNothing);
      await shortcut(LogicalKeyboardKey.keyL);
      expect(find.text('draft'), findsOneWidget);
      expect(input.hasFocus, isTrue);
    },
  );
}
