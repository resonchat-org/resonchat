// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Telegram Desktop chat-list selection: right-click "Select", shift-click range
// selection, Escape to leave, and the bulk selection context menu.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/providers.dart' show chatsProvider;
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/chats_page.dart';

void main() {
  const account = StoredAccount(
    id: 'a',
    config: XmppConfig('alice@example.org', '', null),
  );
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);
  AccountChat entry(String id, String name, int day) => AccountChat(
    account: account,
    chat: Conversation(
      id: id,
      conversationName: name,
      lastActivity: DateTime(2026, 1, day),
      notifyMode: ChatNotifyMode.all,
      unreadCount: 0,
      unreadMentions: 0,
    ),
  );
  final chats = [
    entry('carol@example.org', 'Carol', 3),
    entry('bob@example.org', 'Bob', 2),
    entry('alice@example.org', 'Alice', 1),
  ];

  Future<void> mount(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 700);
    addTearDown(tester.view.reset);
    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    final container = ProviderContainer(
      overrides: [chatsProvider.overrideWith((_) => Stream.value(chats))],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: ChatsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> secondaryTap(WidgetTester tester, String name) async {
    await tester.tap(
      find.text(name),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'right-click Select enters action mode, bulk menu can clear, Escape exits',
    (tester) async {
      await mount(tester);
      final l = tester.element(find.byType(ChatsPage)).l10n;
      expect(find.text(l.tabChats), findsOneWidget);

      await secondaryTap(tester, 'Carol');
      expect(find.text(l.select), findsOneWidget);
      await tester.tap(find.text(l.select));
      await tester.pumpAndSettle();
      expect(find.text(l.selectedCount(1)), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);

      // Right-click in selection mode opens the bulk menu instead of a
      // single-chat menu or toggling the row.
      await secondaryTap(tester, 'Carol');
      expect(find.text(l.clearSelection), findsOneWidget);
      expect(find.text(l.broadcastMessage), findsOneWidget);
      expect(find.byTooltip(l.broadcastMessage), findsOneWidget);
      expect(find.text(l.mute), findsOneWidget);
      expect(find.text(l.archive), findsOneWidget);
      await tester.tap(find.text(l.clearSelection));
      await tester.pumpAndSettle();
      expect(find.text(l.tabChats), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);

      // Escape also clears an active chat-list selection.
      await secondaryTap(tester, 'Carol');
      await tester.tap(find.text(l.select));
      await tester.pumpAndSettle();
      expect(find.text(l.selectedCount(1)), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text(l.tabChats), findsOneWidget);
    },
    variant: desktop,
  );

  testWidgets('Shift-click selects a range of chats from the anchor', (
    tester,
  ) async {
    await mount(tester);
    final l = tester.element(find.byType(ChatsPage)).l10n;
    await secondaryTap(tester, 'Carol');
    await tester.tap(find.text(l.select));
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();
    expect(find.text(l.selectedCount(2)), findsOneWidget);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(find.text(l.selectedCount(3)), findsOneWidget);
  }, variant: desktop);
}
