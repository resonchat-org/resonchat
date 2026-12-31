// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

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
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/chat_row.dart';
import 'package:resonchat/ui_features/chats/swipe_action.dart';

void main() {
  const account = StoredAccount(
    id: 'a',
    config: XmppConfig('alice@example.org', '', null),
  );
  final mobile = TargetPlatformVariant.only(TargetPlatform.android);

  Future<void> mount(
    WidgetTester tester,
    Widget child, {
    ChatSwipeAction? swipeAction,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(
      defaultTargetPlatform == TargetPlatform.linux ? 1100 : 390,
      740,
    );
    addTearDown(tester.view.reset);
    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    if (swipeAction != null) {
      await saveChatSwipeAction(swipeAction, prefs);
    }
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeTokens.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  ChatRow row({
    VoidCallback? onOpen,
    bool unread = false,
    bool selectionMode = false,
    bool selected = false,
    VoidCallback? onToggleSelected,
    VoidCallback? onSelect,
    ValueChanged<Offset>? onSelectionMenu,
  }) => ChatRow(
    entry: AccountChat(
      account: account,
      chat: Conversation(
        id: 'bob@example.org',
        conversationName: 'Bob',
        lastActivity: DateTime(2026, 1, 2),
        notifyMode: ChatNotifyMode.all,
        unreadCount: unread ? 2 : 0,
        unreadMentions: 0,
      ),
    ),
    selectionMode: selectionMode,
    selected: selected,
    onToggleSelected: onToggleSelected,
    onSelect: onSelect,
    onSelectionMenu: onSelectionMenu,
    onOpen: onOpen ?? () {},
  );

  test('swipe action preference defaults safely and round-trips', () async {
    final prefs = GlobalDatabase(NativeDatabase.memory());
    addTearDown(prefs.close);
    expect(await loadChatSwipeAction(prefs), ChatSwipeAction.archive);
    await saveChatSwipeAction(ChatSwipeAction.read, prefs);
    expect(await loadChatSwipeAction(prefs), ChatSwipeAction.read);
    await prefs.preferencesDao.setString(prefChatSwipeActionKey, 'corrupt');
    expect(await loadChatSwipeAction(prefs), ChatSwipeAction.archive);
  });

  testWidgets(
    'long-press opens the mobile action sheet without opening the chat',
    (tester) async {
      var opened = 0;
      await mount(tester, ListView(children: [row(onOpen: () => opened++)]));
      final l = tester.element(find.byType(ChatRow)).l10n;

      await tester.longPress(find.byType(ChatRow));
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text(l.pin), findsOneWidget);
      expect(find.text(l.mute), findsOneWidget);
      expect(find.text(l.markUnread), findsOneWidget);
      expect(find.text(l.archive), findsOneWidget);
      expect(opened, 0);
    },
    variant: mobile,
  );

  testWidgets(
    'swipe reveals only the configured action instead of four buttons',
    (tester) async {
      await mount(
        tester,
        ListView(children: [row()]),
        swipeAction: ChatSwipeAction.read,
      );
      final l = tester.element(find.byType(ChatRow)).l10n;

      await tester.drag(find.byType(ChatRow), const Offset(-220, 0));
      await tester.pumpAndSettle();

      expect(find.text(l.markUnread), findsOneWidget);
      expect(find.text(l.archive), findsNothing);
      expect(find.text(l.pin), findsNothing);
      expect(find.text(l.mute), findsNothing);
    },
    variant: mobile,
  );

  testWidgets('selection mode shows a check and toggles instead of opening', (
    tester,
  ) async {
    var toggled = 0;
    await mount(
      tester,
      ListView(
        children: [
          row(
            selectionMode: true,
            selected: true,
            onToggleSelected: () => toggled++,
            onOpen: () => fail('selection tap opened the chat'),
          ),
        ],
      ),
    );
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    await tester.tap(find.byType(ChatRow));
    await tester.pumpAndSettle();
    expect(toggled, 1);
  }, variant: mobile);

  testWidgets('desktop right-click menu offers Select and enters action mode', (
    tester,
  ) async {
    var selected = 0;
    await mount(tester, ListView(children: [row(onSelect: () => selected++)]));
    final l = tester.element(find.byType(ChatRow)).l10n;
    await tester.tapAt(
      tester.getCenter(find.byType(ChatRow)),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text(l.pin), findsOneWidget);
    expect(find.text(l.select), findsOneWidget);
    await tester.tap(find.text(l.select));
    await tester.pumpAndSettle();
    expect(selected, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'desktop right-click in selection mode opens the bulk menu, not a toggle',
    (tester) async {
      Offset? position;
      var toggled = 0;
      await mount(
        tester,
        ListView(
          children: [
            row(
              selectionMode: true,
              selected: true,
              onToggleSelected: () => toggled++,
              onSelectionMenu: (pos) => position = pos,
            ),
          ],
        ),
      );
      await tester.tapAt(
        tester.getCenter(find.byType(ChatRow)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(position, isNotNull);
      expect(toggled, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
