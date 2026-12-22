// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/ui_features/chats/chat_row.dart';
import 'package:resonchat/ui_features/contacts/desktop_contacts.dart';
import 'package:resonchat/ui_features/contacts/groups_bookmarks_page.dart';

void main() {
  const account = StoredAccount(
    id: 'a',
    config: XmppConfig('alice@example.org', '', null),
  );
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);
  Future<ProviderContainer> mount(WidgetTester tester, Widget child) async {
    final hub = AccountHub(protocols: []);
    installAccountHub(hub);
    addTearDown(hub.dispose);
    final prefs = PrefsDatabase(NativeDatabase.memory());
    installAppPrefs(prefs);
    addTearDown(prefs.close);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('desktop group click previews, double click opens one chat', (
    tester,
  ) async {
    var opened = 0;
    final group = AccountBookmark(
      account: account,
      roomId: 'group@example.org',
      displayName: 'Group',
      open: () async {
        opened++;
      },
    );
    final container = await mount(
      tester,
      DesktopContacts(
        contacts: const [],
        groups: [group],
        list: ListView(
          children: [GroupBookmarkTile(row: group, showAccountColor: false)],
        ),
      ),
    );
    final row = find.byType(GroupBookmarkTile);
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsWidgets);
    expect(opened, 0);
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(container.read(selectedChatArgsProvider)?.chatKey, group.ref.key);
  }, variant: desktop);

  testWidgets('right click exposes chat actions without opening the chat', (
    tester,
  ) async {
    await mount(
      tester,
      ListView(
        children: [
          ChatRow(
            entry: AccountChat(
              account: account,
              chat: Conversation(
                id: 'bob@example.org',
                conversationName: 'Bob',
                lastActivity: DateTime(2026),
              ),
            ),
            onOpen: () => fail('right click opened the chat'),
          ),
        ],
      ),
    );
    final row = find.byType(ChatRow);
    final l = tester.element(row).l10n;
    await tester.tap(
      row,
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    for (final label in [l.pin, l.mute, l.markUnread, l.archive]) {
      expect(find.text(label), findsOneWidget);
    }
  }, variant: desktop);
}
