// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/app_wiring.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/pending.dart';
import 'package:resonchat/state/providers.dart'
    show
        archivedChatsProvider,
        bookmarksProvider,
        chatsProvider,
        homeTabIndexProvider;
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/navigation/routes.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/list_cell.dart';
import 'package:resonchat/ui_core/widgets/list_search_field.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/accounts/account_tile.dart';
import 'package:resonchat/ui_features/accounts/desktop_account_menu.dart';
import 'package:resonchat/ui_features/accounts/xmpp/account_profile_page.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/appearance/wallpaper_preferences.dart';
import 'package:resonchat/ui_features/chat/chat_page.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer_panel.dart';
import 'package:resonchat/ui_features/chat/composer/chat_input_bar.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';
import 'package:resonchat/ui_features/chats/chat_row.dart';
import 'package:resonchat/ui_features/chats/chats_filter_bar.dart';
import 'package:resonchat/ui_features/chats/chats_page.dart';
import 'package:resonchat/ui_features/chats/search.dart';
import 'package:resonchat/ui_features/contacts/contacts_page.dart';
import 'package:resonchat/ui_features/contacts/contacts_tiles.dart';
import 'package:resonchat/ui_features/contacts/desktop_contacts.dart';
import 'package:resonchat/ui_features/contacts/groups_bookmarks_page.dart';
import 'package:resonchat/ui_features/contacts/xmpp/contact_profile_page.dart';
import 'package:resonchat/ui_features/home/home_shell.dart';
import 'package:resonchat/ui_features/pending/pending_requests_page.dart';
import 'package:resonchat/ui_features/profile/chat_profile_sections.dart';
import 'package:resonchat/ui_features/room/xmpp/room_profile_page.dart';
import 'package:resonchat/ui_features/settings/wallpaper_settings.dart';

class _OfflineXmpp extends XmppProtocol {
  _OfflineXmpp() : super(wakeScheduler: NoopWakeScheduler());

  @override
  Future<XmppSession> openSession(
    StoredAccount account,
    AccountDatabase db,
    ConversationVisibility visibility,
  ) async => XmppSession(
    owner: this,
    account: account,
    db: db,
    visibility: visibility,
    xmpp: XmppService(),
  );
}

class _WorkspaceDatabase extends AccountDatabase {
  _WorkspaceDatabase() : super(NativeDatabase.memory());

  bool closed = false;

  @override
  Future<void> close() async {
    await super.close();
    closed = true;
  }
}

void main() {
  const account = StoredAccount(
    id: 'a',
    config: XmppConfig('alice@example.org', '', null),
  );
  const chatKey = 'a\x1fpeer@example.org';
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);
  Future<ProviderContainer> mount(
    WidgetTester tester,
    Widget child, {
    List<AccountBookmark>? bookmarks,
    AccountChat? archived,
    bool openAccount = false,
    List<Override> overrides = const [],
  }) async {
    if (defaultTargetPlatform == TargetPlatform.linux &&
        tester.view.devicePixelRatio != 1) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 740);
      addTearDown(tester.view.reset);
    }
    final hub = AccountHub(
      protocols: [if (openAccount) _OfflineXmpp()],
      openDatabase: (_) async => _WorkspaceDatabase(),
    );
    installAccountHub(hub);
    addTearDown(hub.dispose);
    final prefs = GlobalDatabase(NativeDatabase.memory());
    installGlobalDatabase(prefs);
    addTearDown(prefs.close);
    if (openAccount) {
      FlutterSecureStorage.setMockInitialValues({});
      await globalDatabase.accountsDao.saveAll([account]);
      await hub.openSessions();
      await hub
          .database(account.id)
          .conversationsDao
          .upsertChat('peer@example.org');
    }
    final container = ProviderContainer(
      overrides: [
        if (archived != null) ...[
          chatsProvider.overrideWith((_) => Stream.value([])),
          archivedChatsProvider.overrideWith((_) => Stream.value([archived])),
        ],
        if (bookmarks != null)
          bookmarksProvider.overrideWith((_) => Stream.value(bookmarks)),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('com.llfbandit.app_links/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          onGenerateRoute: buildAppRoute,
          builder: (context, child) =>
              Theme.of(context).platform == TargetPlatform.linux
              ? ShellOverlay(child: DesktopWindows(child: child!))
              : child!,
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Widget largeTextDark(Widget child) => Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: const TextScaler.linear(1.3),
        disableAnimations: true,
      ),
      child: Theme(data: AppThemeTokens.dark(), child: child),
    ),
  );

  Future<void> expectChatClosed(
    WidgetTester tester,
    _WorkspaceDatabase db,
  ) async {
    await tester.pumpAndSettle();
    expect(find.byType(ChatPage, skipOffstage: false), findsNothing);
    // Stream cancellation crosses between the real microtask queue and
    // Flutter's fake clock. A paused query would keep close pending forever.
    for (var i = 0; i < 10 && !db.closed; i++) {
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
    }
    expect(db.closed, isTrue);
  }

  Future<void> confirmRemoval(WidgetTester tester, AppLocalizations l) async {
    final db = accountHub.database(account.id) as _WorkspaceDatabase;
    await tester.tap(find.widgetWithText(TextButton, l.removeAccount));
    // Typing may time out while the workspace is still waiting for a frame.
    await tester.pump(const Duration(seconds: 8));
    await expectChatClosed(tester, db);
    expect(accountHub.accounts, isEmpty);
  }

  for (final group in [false, true]) {
    testWidgets(
      'XMPP details offer notifications without chat appearance (group: $group)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(440, 2600);
        addTearDown(tester.view.reset);
        await mount(tester, const SizedBox.shrink(), openAccount: true);
        if (group) {
          await accountHub
              .database(account.id)
              .conversationsDao
              .upsertChat('peer@example.org', isGroup: true);
        }
        final profile = group
            ? const RoomProfilePage(chatJid: chatKey)
            : const XmppContactProfilePage(chatJid: chatKey);
        Navigator.of(tester.element(find.byType(Scaffold)))
            .push(MaterialPageRoute<void>(builder: (_) => profile));
        await tester.pumpAndSettle();
        final l = tester.element(find.byWidget(profile)).l10n;
        expect(find.byType(ChatNotifySection), findsOneWidget);
        expect(find.text(l.appearance), findsNothing);
        expect(find.text(l.appearanceBackground), findsNothing);
        expect(find.byType(WallpaperSetting), findsNothing);
        expect(find.text('Bubble shape'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'live wallpaper effects stay behind the transcript and composer',
    (tester) async {
      final bytes = img.encodePng(img.Image(width: 24, height: 32));
      const photo = ChatAppearance(
        wallpaper: Wallpaper.custom,
        imageSlot: 0,
        blur: 12,
        filter: WallpaperFilter.theme,
        strength: .25,
      );
      final container = await mount(
        tester,
        const HomeShell(),
        openAccount: true,
        overrides: [
          wallpaperBytesProvider(photo.imageKey!).overrideWith((_) => bytes),
        ],
      );
      final db = accountHub.database(account.id);
      await db.conversationsDao.setChatAppearance('peer@example.org', '11');
      await db.messagesDao.insertMessageRow(
        MessagesCompanion.insert(
          chatJid: 'peer@example.org',
          sender: 'me',
          body: 'hello',
          incoming: false,
        ),
      );
      openChat(tester.element(find.byType(HomeShell)), chatKey);
      await tester.pumpAndSettle();
      final wallpaper = find.byType(WallpaperSurface);
      expect(
        tester.widget<WallpaperSurface>(wallpaper).appearance.wallpaper,
        Wallpaper.none,
      );
      await tester.runAsync(
        () => precacheImage(wallpaperPhoto(bytes), tester.element(wallpaper)),
      );
      await globalDatabase.preferencesDao.setString(
        prefChatWallpaperKey,
        photo.toPreference(),
      );
      container.invalidate(globalWallpaperProvider);
      await tester.pumpAndSettle();
      final surface = tester.widget<WallpaperSurface>(wallpaper);
      expect(surface.bytes, same(bytes));
      final tint = tester.widget<ColorFiltered>(
        find.descendant(of: wallpaper, matching: find.byType(ColorFiltered)),
      );
      expect(
        tint.colorFilter,
        ColorFilter.mode(
          surface.accent.withValues(alpha: .25),
          BlendMode.srcATop,
        ),
      );
      for (final type in [ImageFiltered, ColorFiltered]) {
        expect(
          find.descendant(of: wallpaper, matching: find.byType(type)),
          findsOneWidget,
        );
        for (final foreground in [MessageBubble, ChatInputBar]) {
          expect(find.byType(foreground), findsOneWidget);
          expect(
            find.ancestor(
              of: find.byType(foreground),
              matching: find.byType(type),
            ),
            findsNothing,
          );
        }
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'XMPP account actions open the shared block list with stored entries',
    (tester) async {
      await mount(tester, largeTextDark(const HomeShell()), openAccount: true);
      await accountHub
          .database(account.id)
          .contactsDao
          .addBlocked('blocked@example.org');
      final context = tester.element(find.byType(HomeShell));
      final l = context.l10n;
      openAccountProfile(AppNavigator.of(context), account);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.actions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.blockedContacts));
      await tester.pumpAndSettle();
      expect(find.text('blocked@example.org'), findsOneWidget);
      expect(find.byTooltip(l.addBlockedContact), findsOneWidget);
      expect(find.byType(AccountProfilePage), findsOneWidget);
    },
    variant: desktop,
  );

  testWidgets(
    'thread settings update an open chat and release the filter',
    (tester) async {
      final mobile = defaultTargetPlatform == TargetPlatform.android;
      if (mobile) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 740);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final container = await mount(
        tester,
        mobile ? const HomeShell() : largeTextDark(const HomeShell()),
        openAccount: true,
      );
      final db = accountHub.database(account.id);
      if (mobile) {
        await db.conversationsDao.upsertChat(
          'peer@example.org',
          isGroup: true,
          mucNick: 'Alice',
        );
      }
      final toggle = container.read(showThreadFeatureProvider.notifier);
      await toggle.setEnabled(true);
      final context = tester.element(find.byType(HomeShell));
      openChat(context, chatKey, threadId: 'first', lockThread: true);
      await tester.pumpAndSettle();
      ChatComposerPanel composer() =>
          tester.widget<ChatComposerPanel>(find.byType(ChatComposerPanel));
      expect(composer().thread?.locked, isTrue);
      Future<void> incoming(String topic) async {
        await db.messagesDao.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: 'peer@example.org',
            sender: 'peer@example.org/x',
            body: topic,
            incoming: true,
            threadId: Value(topic),
          ),
        );
        await tester.pumpAndSettle();
      }

      await incoming('second');
      expect(composer().thread?.id, 'first');
      expect(
        find.descendant(
          of: find.byType(ChatPage),
          matching: find.text('second'),
        ),
        findsNothing,
      );
      await toggle.setEnabled(false);
      await tester.pumpAndSettle();
      expect(composer().thread, isNull);
      expect(
        find.descendant(
          of: find.byType(ChatPage),
          matching: find.text('second'),
        ),
        findsOneWidget,
      );
      await toggle.setEnabled(true);
      await tester.pumpAndSettle();
      if (mobile) {
        expect(composer().thread?.id, isEmpty);
        await container
            .read(followThreadInChannelProvider.notifier)
            .setEnabled(true);
        await tester.pumpAndSettle();
      }
      expect(composer().thread?.id, 'second');
      await incoming('third');
      expect(composer().thread?.id, 'third');
      if (mobile) {
        await container
            .read(followThreadInChannelProvider.notifier)
            .setEnabled(false);
        await tester.pumpAndSettle();
        expect(composer().thread?.id, isEmpty);
        await incoming('fourth');
        expect(composer().thread?.id, isEmpty);
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );

  testWidgets('offline text stays queued without a separate chat banner', (
    tester,
  ) async {
    await mount(tester, largeTextDark(const HomeShell()), openAccount: true);
    final box = accountHub.outbox(account.id);
    final context = tester.element(find.byType(HomeShell));
    const text = 'pending offline text';
    final chats = accountHub.database(account.id).conversationsDao;
    await chats.setTrackOverride('peer@example.org', Track.none);
    await chats.acknowledgePlaintext('peer@example.org');
    expect(
      await box.submit(
        'peer@example.org',
        const TextContent(text),
        context.l10n,
      ),
      isA<Accepted>(),
    );
    openChat(context, chatKey);
    await tester.pumpAndSettle();
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byIcon(Icons.outbox_outlined), findsNothing);
    expect(find.textContaining(text, findRichText: true), findsWidgets);
    expect(
      await accountHub
          .database(account.id)
          .outboxDao
          .pending('peer@example.org')
          .then((jobs) => jobs.map((job) => job.body)),
      contains(text),
    );
  }, variant: desktop);

  testWidgets(
    'a stale desktop selection never mounts a chat or reads its draft',
    (tester) async {
      final container = await mount(tester, largeTextDark(const HomeShell()));
      final context = tester.element(find.byType(HomeShell));
      openChat(context, 'malformed');
      expect(container.read(selectedChatArgsProvider), isNull);
      container.read(selectedChatArgsProvider.notifier).state =
          const OpenChatArgs('gone\x1fpeer');
      await tester.pumpAndSettle();
      expect(find.byType(ChatPage), findsNothing);
      expect(find.text(context.l10n.selectConversation), findsOneWidget);
    },
    variant: desktop,
  );

  testWidgets(
    'removing the open account dismisses its chat and ignores late links',
    (tester) async {
      final container = await mount(
        tester,
        largeTextDark(const AppWiring(child: HomeShell())),
        openAccount: true,
      );
      final context = tester.element(find.byType(HomeShell));
      final l = context.l10n;
      openChat(context, chatKey);
      await tester.pumpAndSettle();
      expect(find.byType(ChatPage), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(ChatPage),
          matching: find.byType(TextField),
        ),
        'unsent',
      );
      await tester.pumpAndSettle();
      openAccountProfile(AppNavigator.of(context), account);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.actions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.removeAccount));
      await tester.pumpAndSettle();
      await confirmRemoval(tester, l);
      expect(container.read(selectedChatArgsProvider), isNull);
      expect(find.byType(AccountProfilePage), findsNothing);
      openChat(context, chatKey);
      expect(container.read(selectedChatArgsProvider), isNull);
      await tester.pumpAndSettle();
      expect(find.text(l.selectConversation), findsOneWidget);
    },
    variant: desktop,
  );

  testWidgets(
    'a composer from a disabled session cannot edit the reopened chat',
    (tester) async {
      final container = await mount(
        tester,
        const AppWiring(child: HomeShell()),
        openAccount: true,
      );
      final context = tester.element(find.byType(HomeShell));
      openChat(context, chatKey);
      await tester.pumpAndSettle();
      final oldInput = tester
          .widget<ChatInputBar>(find.byType(ChatInputBar))
          .onChanged;
      final db = accountHub.database(account.id) as _WorkspaceDatabase;
      final disabling = accountHub.setEnabled(account.id, false);
      await expectChatClosed(tester, db);
      await disabling;
      expect(container.read(selectedChatArgsProvider), isNull);
      await accountHub.setEnabled(account.id, true);
      await tester.pumpAndSettle();
      expect(find.byType(ChatPage), findsNothing);
      openChat(context, chatKey);
      await tester.pumpAndSettle();
      tester.widget<ChatInputBar>(find.byType(ChatInputBar)).onChanged('new');
      await tester.pumpAndSettle();
      oldInput('late input');
      await tester.pumpAndSettle();
      expect(
        await accountHub
            .database(account.id)
            .draftsDao
            .draft('peer@example.org'),
        'new',
      );
      clearSelectedChat(context);
      await tester.pumpAndSettle();
    },
    variant: desktop,
  );

  for (final linked in [true, false]) {
    testWidgets(
      'an incoming ${linked ? 'linked' : 'text'} quote reveals my original between the chat bars',
      (tester) async {
        final isDesktop = defaultTargetPlatform == TargetPlatform.linux;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(isDesktop ? 1100 : 390, 740);
        addTearDown(tester.view.reset);
        await mount(tester, const HomeShell(), openAccount: true);
        final db = accountHub.database(account.id);
        const original = 'Original sentence';
        // Exercise a nearby row hidden by the header and a distant unbuilt row.
        final count = linked ? 17 : 30;
        for (var i = 0; i < count; i++) {
          await db.messagesDao.insertMessageRow(
            MessagesCompanion.insert(
              chatJid: 'peer@example.org',
              sender: 'me',
              stanzaId: Value('sent-$i'),
              body: i == 5 ? original : 'Other message $i',
              incoming: false,
            ),
          );
        }
        await db.messagesDao.insertMessageRow(
          MessagesCompanion.insert(
            chatJid: 'peer@example.org',
            sender: 'peer@example.org/x',
            stanzaId: const Value('reply'),
            replyTo: Value(linked ? 'sent-5' : ''),
            replyBody: Value(linked ? original : ''),
            body: linked ? 'Answer' : '> $original\n\nAnswer',
            incoming: true,
          ),
        );
        await tester.tap(find.byType(ChatRow));
        await tester.pumpAndSettle();
        final target = find.byWidgetPredicate(
          (w) => w is MessageBubble && w.text == original,
        );
        final quote = find.descendant(
          of: find.widgetWithText(MessageBubble, 'Answer'),
          matching: find.text(original),
        );
        final sentence = find.descendant(
          of: target,
          matching: find.text(original),
        );
        expect(sentence.hitTestable(), findsNothing);
        await tester.tap(
          quote,
          kind: isDesktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(sentence.hitTestable(), findsOneWidget);
        final chat = find.byType(ChatPage);
        if (isDesktop) {
          final l = tester.element(chat).l10n;
          expect(find.byIcon(Icons.calendar_month), findsNothing);
          expect(find.byTooltip(l.searchInChat), findsOneWidget);
        }
        final header = find.descendant(of: chat, matching: find.byType(AppBar));
        final bounds = tester.getRect(target);
        expect(bounds.top, greaterThanOrEqualTo(tester.getRect(header).bottom));
        expect(
          bounds.bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(ChatInputBar)).top),
        );
        await tester.pump(const Duration(seconds: 1));
        if (isDesktop) {
          clearSelectedChat(tester.element(chat));
        } else {
          await tester.pageBack();
        }
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.linux,
      }),
    );
  }

  testWidgets('incoming text quotes use a reply card and copy in full', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await mount(tester, const HomeShell(), openAccount: true);
    const message =
        '» > Nested line\r\n» First line\r\n> Second line\r\n\r\nAnswer';
    final db = accountHub.database(account.id);
    await db.messagesDao.insertMessageRow(
      MessagesCompanion.insert(
        chatJid: 'peer@example.org',
        sender: 'peer@example.org/x',
        body: message,
        incoming: true,
      ),
    );
    await tester.tap(find.byType(ChatRow));
    await tester.pumpAndSettle();
    final l = tester.element(find.byType(ChatPage)).l10n;
    expect(find.byIcon(Icons.calendar_month), findsNothing);
    expect(find.text(l.reply), findsOneWidget);
    expect(find.textContaining('Nested line'), findsOneWidget);
    expect(find.text('First line\r\nSecond line'), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.text('Answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.copyText));
    await tester.pumpAndSettle();
    expect(copied, message);
    await tester.pageBack();
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('mobile header and composer share a lighter glass tint', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mount(tester, const HomeShell(), openAccount: true);
    await tester.tap(find.byType(ChatRow));
    await tester.pumpAndSettle();
    final chat = find.byType(ChatPage);
    void checkPanels(Type bar, int count) {
      final region = find.descendant(of: chat, matching: find.byType(bar));
      final scheme = Theme.of(tester.element(region)).colorScheme;
      final panels = tester.widgetList<GlassPanel>(
        find.descendant(of: region, matching: find.byType(GlassPanel)),
      );
      expect(panels, hasLength(count));
      expect(
        panels.map((panel) => panel.fill),
        everyElement(chatBarGlassFill(scheme)),
      );
    }

    checkPanels(AppBar, 3);
    checkPanels(ChatInputBar, 1);
    tester.view.physicalSize = const Size(1100, 844);
    await tester.pumpAndSettle();
    // The split layout has a chat list instead of a back button.
    checkPanels(AppBar, 2);
    checkPanels(ChatInputBar, 1);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    checkPanels(AppBar, 3);
    await tester.pageBack();
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final withChat in [true, false]) {
    testWidgets(
      'mobile removal from ${withChat ? 'a chat' : 'the inbox'} keeps Me open',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        await mount(tester, const HomeShell(), openAccount: true);
        final context = tester.element(find.byType(HomeShell));
        final navigator = Navigator.of(context);
        final l = context.l10n;
        expect(find.byType(ChatRow), findsOneWidget);
        if (withChat) {
          await tester.tap(find.byType(ChatRow));
          await tester.pumpAndSettle();
          expect(find.byType(ChatPage), findsOneWidget);
        }
        navigator.pushNamed('/me');
        await tester.pumpAndSettle();
        await tester.longPress(find.text(account.label));
        await tester.pumpAndSettle();
        await confirmRemoval(tester, l);
        expect(find.text(l.noAccountsYet), findsOneWidget);
        navigator.pop();
        await tester.pumpAndSettle();
        expect(navigator.canPop(), isFalse);
        expect(find.byType(ChatRow), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('global search selects and clears an archived room', (
    tester,
  ) async {
    final archived = AccountChat(
      account: account,
      chat: Conversation(
        id: 'room@example.org',
        conversationName: 'Weekend club',
        lastActivity: DateTime(2026),
        isGroup: true,
        archived: true,
      ),
    );
    await mount(tester, const SearchPage(), archived: archived);
    final l = tester.element(find.byType(SearchPage)).l10n;
    await tester.tap(find.text(l.filterConversation));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'ROOM@');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weekend club'));
    await tester.pumpAndSettle();
    expect(find.text(l.searchInChat), findsOneWidget);
    expect(find.byTooltip(l.filterDate), findsOneWidget);
    expect(find.text('Weekend club'), findsOneWidget);
    expect(find.text(l.filterSender), findsOneWidget);
    tester
        .widget<InputChip>(find.widgetWithText(InputChip, 'Weekend club'))
        .onDeleted!();
    await tester.pumpAndSettle();
    expect(find.text(l.filterConversation), findsOneWidget);
  }, variant: desktop);

  testWidgets(
    'directory search clears the query and refreshes without changing height',
    (tester) async {
      final submitted = <String>[];
      await mount(tester, ListSearchField(onSubmitted: submitted.add));
      final field = find.byType(TextField);
      final height = tester.getSize(field).height;
      await tester.enterText(field, 'team');
      await tester.pumpAndSettle();
      expect(tester.getSize(field).height, height);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.tap(find.byTooltip(tester.element(field).l10n.clear));
      await tester.pumpAndSettle();
      expect(submitted, ['team', '']);
      expect(tester.getSize(field).height, height);
      expect(find.byIcon(Icons.clear), findsNothing);
    },
  );

  testWidgets('narrow desktop retains the desktop account menu', (
    tester,
  ) async {
    await mount(
      tester,
      AccountFilterOverlay(
        accounts: const [account],
        selectedAccountId: null,
        onSelected: (_) {},
        builder: (button) => Align(alignment: Alignment.topLeft, child: button),
      ),
    );
    Future<void> resize(double width) async {
      tester.view.physicalSize = Size(width, 740);
      await tester.pumpAndSettle();
    }

    await resize(390);
    final state = tester.state(find.byType(DesktopAccountMenu));
    final menu = find.byIcon(Icons.menu);
    final all = find.text(tester.element(menu).l10n.filterAllAccounts);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(all, findsOneWidget);
    await resize(1100);
    await resize(390);
    expect(tester.state(find.byType(DesktopAccountMenu)), same(state));
  }, variant: desktop);

  testWidgets('desktop filter selects a single account and can reset to all', (
    tester,
  ) async {
    final namedAccount = account.copyWith(
      displayName: 'Alice with a very long account display name',
    );
    String? selected;
    await mount(
      tester,
      largeTextDark(
        StatefulBuilder(
          builder: (context, setState) => AccountFilterOverlay(
            accounts: [
              namedAccount,
              const StoredAccount(
                id: 'b',
                config: XmppConfig('bob@example.org', '', null),
                enabled: false,
              ),
            ],
            selectedAccountId: selected,
            onSelected: (value) => setState(() => selected = value),
            builder: (button) =>
                Align(alignment: Alignment.topLeft, child: button),
          ),
        ),
      ),
    );
    final menu = find.byIcon(Icons.menu);
    final all = tester.element(menu).l10n.filterAllAccounts;
    await tester.tap(menu);
    await tester.pump();
    final reveal = find.byType(PanelMenuReveal);
    expect(
      tester.widget<PanelMenuReveal>(reveal).animation.isCompleted,
      isTrue,
    );
    final rows = tester.widgetList<MenuItemButton>(find.byType(MenuItemButton));
    expect(rows.last.onPressed, isNull);
    expect(rows.first.trailingIcon, isNotNull);
    final label = find.text(namedAccount.label);
    await tester.tap(label);
    await tester.pump();
    await tester.pump();
    expect(reveal, findsNothing);
    expect(selected, account.id);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    final row = find.widgetWithText(MenuItemButton, namedAccount.label);
    final check = find.descendant(of: row, matching: find.byIcon(Icons.check));
    expect(tester.getRect(label).right, lessThan(tester.getRect(check).left));
    expect(tester.getRect(row).width, tester.getRect(reveal).width);
    await tester.tap(find.text(all));
    await tester.pumpAndSettle();
    expect(selected, isNull);
  }, variant: desktop);

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets(
      'chats and contacts align their search fields and account menus',
      (tester) async {
        final desktopLayout = platform == TargetPlatform.linux;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktopLayout ? 1100 : 390, 740);
        addTearDown(tester.view.reset);
        final contacts = ValueNotifier(false);
        addTearDown(contacts.dispose);
        await mount(
          tester,
          ValueListenableBuilder(
            valueListenable: contacts,
            builder: (_, showContacts, _) {
              if (showContacts) return const ContactsPage();
              if (!desktopLayout) return const ChatsPage();
              return const TwoColumnLayout(
                list: ChatsPage(),
                detail: SizedBox(),
              );
            },
          ),
        );
        final search = find.byType(TextField);
        final menu = find.byIcon(Icons.menu);
        final searchRect = tester.getRect(search);
        final menuRect = tester.getRect(menu);
        expect(
          find.byIcon(Icons.tune),
          desktopLayout ? findsNothing : findsOneWidget,
        );
        late Rect messageField;
        late Size messageWindow;
        if (desktopLayout) {
          await tester.tap(search);
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsOneWidget);
          final field = find.descendant(
            of: find.byType(SearchPage),
            matching: search,
          );
          messageField = tester.getRect(field);
          messageWindow = tester.getSize(find.byType(Dialog));
          tester.testTextInput.enterText('early');
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).controller!.text, 'early');
          await tester.tap(find.byTooltip(tester.element(field).l10n.close));
        } else {
          await tester.enterText(search, 'early');
          await tester.pump();
          await tester.tap(find.byIcon(Icons.clear));
        }
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(search).controller!.text, isEmpty);
        for (final showContacts in [false, true]) {
          contacts.value = showContacts;
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(search).readOnly, desktopLayout);
          expect(tester.getRect(menu), menuRect);
          expect(tester.getRect(search), searchRect);
          await tester.tap(menu);
          await tester.pumpAndSettle();
          final all = find.text(tester.element(search).l10n.filterAllAccounts);
          expect(all, findsOneWidget);
          expect(
            find.ancestor(of: all, matching: find.byType(MenuItemButton)),
            desktopLayout ? findsOneWidget : findsNothing,
          );
          await tester.tap(all);
          await tester.pumpAndSettle();
          expect(all, findsNothing);
        }
        if (desktopLayout) {
          final l = tester.element(search).l10n;
          expect(find.byTooltip(l.pendingRequests), findsNothing);
          await tester.tap(search);
          await tester.pumpAndSettle();
          expect(find.text(l.searchContacts), findsOneWidget);
          expect(find.byType(SearchPage), findsNothing);
          final field = find.descendant(
            of: find.byType(Dialog),
            matching: search,
          );
          expect(tester.getRect(field), messageField);
          expect(tester.getSize(find.byType(Dialog)), messageWindow);
          tester.testTextInput.enterText('Alice');
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).controller!.text, 'Alice');
          expect(find.text(l.noContactsMatch), findsOneWidget);
          await tester.tap(find.byTooltip(l.close));
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(search).controller!.text, isEmpty);
        }
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets('contact search hides matches until typing and respects type', (
    tester,
  ) async {
    await mount(
      tester,
      const ContactsPage(),
      bookmarks: [
        for (var i = 1; i <= 4; i++)
          AccountBookmark(
            account: i == 1
                ? const StoredAccount(
                    id: 'matrix',
                    config: MatrixConfig('@me:test'),
                  )
                : account,
            autoJoin: i == 1 ? null : i != 2,
            roomId: i == 1 ? '!team:test' : 'team$i@example.org',
            displayName: 'Team $i',
            open: () async {},
          ),
      ],
    );
    final l = tester.element(find.byType(TextField)).l10n;
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    Finder inside(Finder finder) =>
        find.descendant(of: find.byType(Dialog), matching: finder);
    final group = inside(find.byType(GroupBookmarkTile));
    final field = inside(find.byType(TextField));
    expect(group, findsNothing);
    await tester.enterText(field, '   ');
    await tester.pumpAndSettle();
    expect(group, findsNothing);
    expect(find.text(l.noContactsMatch), findsNothing);
    await tester.enterText(field, 'Team');
    await tester.pumpAndSettle();
    final toggle = inside(find.byType(SearchExpandToggle));
    expect(group, findsNWidgets(3));
    expect(toggle, findsOneWidget);
    await tester.tap(inside(find.text(l.filterAny)));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.groupsAndChannels).last);
    await tester.pumpAndSettle();
    expect(group, findsNWidgets(4));
    final manual = inside(find.byIcon(Icons.no_meeting_room_outlined));
    expect(manual, findsOneWidget);
    expect(
      find.ancestor(
        of: manual,
        matching: find.widgetWithText(GroupBookmarkTile, 'Team 2'),
      ),
      findsOneWidget,
    );
    expect(toggle, findsNothing);
    await tester.tap(
      inside(find.widgetWithText(InputChip, l.groupsAndChannels)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.contacts).last);
    await tester.pumpAndSettle();
    expect(group, findsNothing);
    expect(find.text(l.noContactsMatch), findsOneWidget);
    await tester.tap(inside(find.byTooltip(l.clear)));
    await tester.pumpAndSettle();
    expect(find.text(l.noContactsMatch), findsNothing);
    expect(group, findsNothing);
  }, variant: desktop);

  testWidgets('desktop group click previews, double click opens one chat', (
    tester,
  ) async {
    var opened = 0;
    final group = AccountBookmark(
      account: account,
      roomId: 'group@example.org',
      displayName: 'Group',
      autoJoin: false,
      open: () async {
        opened++;
      },
    );
    final container = await mount(
      tester,
      DesktopContacts(
        contacts: const [],
        groups: [group],
        list: IdleContactsList(
          contacts: const [],
          bookmarkCount: 1,
          inlineGroups: [group],
          onAddContact: () {},
        ),
      ),
      openAccount: true,
    );
    final row = find.byType(GroupBookmarkTile);
    final header = find.byType(GroupsBookmarkEntry);
    final labels = tester.element(header).l10n;
    expect(find.byTooltip(labels.bookmarkAutoJoinOff), findsOneWidget);
    expect(find.text(group.roomId), findsOneWidget);
    final list = find.byType(IdleContactsList);
    final cells = find.descendant(of: list, matching: find.byType(ListCell));
    final groupCells = find.descendant(
      of: header,
      matching: find.byType(ListCell),
    );
    expect(groupCells, findsNWidgets(2));
    for (final cell in tester.renderObjectList<RenderBox>(cells)) {
      expect(cell.size.width, tester.getSize(list).width);
      expect(cell.size.height, cell == tester.renderObject(row) ? 60 : 56);
    }
    expect(tester.widget<ListCell>(groupCells.first).selected, isTrue);
    final arrow = find.descendant(
      of: header,
      matching: find.byIcon(Icons.expand_more),
    );
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(tester.widget<ListCell>(groupCells.first).selected, isFalse);
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byTooltip(labels.bookmarkAutoJoinOff), findsNWidgets(2));
    expect(find.text(labels.contactOwnerAccount), findsNothing);
    expect(find.byType(SelectableText), findsWidgets);
    expect(opened, 0);
    expect(tester.widget<ListCell>(groupCells.first).selected, isFalse);
    expect(tester.widget<ListCell>(groupCells.last).selected, isTrue);
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(container.read(selectedChatArgsProvider)?.chatKey, group.ref.key);
  }, variant: desktop);

  for (final (language, large, resize) in [
    ('en', false, 100.0),
    ('zh', false, 0.0),
    ('zh', true, -80.0),
  ]) {
    testWidgets(
      'desktop blog filters line up with chat filters ($language, large: $large)',
      (tester) async {
        tester.platformDispatcher.localesTestValue = [Locale(language)];
        addTearDown(tester.platformDispatcher.clearLocalesTestValue);
        final container = await mount(
          tester,
          large ? largeTextDark(const HomeShell()) : const HomeShell(),
          openAccount: true,
        );
        if (resize != 0) {
          await tester.drag(find.byType(WorkspaceDivider), Offset(resize, 0));
          await tester.pumpAndSettle();
        }
        final l = tester.element(find.byType(HomeShell)).l10n;
        expect(l.localeName, language);
        Rect button(String label) => tester.getRect(
          find
              .ancestor(of: find.text(label), matching: find.byType(InkWell))
              .first,
        );
        final messages = button(l.messages);
        final unread = button(l.unread);
        if (language == 'zh' && !large) expect(messages.width, 64);
        container.read(homeTabIndexProvider.notifier).state = 2;
        await tester.pumpAndSettle();
        expect(button(l.blogPosts), messages);
        expect(button(l.followSuggestions), unread);
        await tester.tap(find.text(l.followSuggestions));
        await tester.pumpAndSettle();
        expect(button(l.followSuggestions), unread);
        final text = tester.renderObject<RenderBox>(
          find.text(l.followSuggestions),
        );
        expect(
          text.size.width,
          greaterThanOrEqualTo(text.getMaxIntrinsicWidth(double.infinity)),
        );
      },
      variant: desktop,
    );
  }

  testWidgets(
    'filter follows text size and pane width without stale measurements',
    (tester) async {
      var scope = ChatsListScope.messages;
      var scale = 1.0;
      var width = 360.0;
      late StateSetter update;
      await mount(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: width,
                child: ChatsFilterBar(
                  scope: scope,
                  onScopeChanged: (next) => setState(() => scope = next),
                ),
              ),
            );
          },
        ),
      );
      final bar = find.byType(ChatsFilterBar);
      final l = tester.element(bar).l10n;
      final fill = find.descendant(
        of: bar,
        matching: find.byType(FractionallySizedBox),
      );
      await tester.tap(find.text(l.unread));
      await tester.pumpAndSettle();
      expect(scope, ChatsListScope.unread);
      for (final value in [0.85, 1.0, 1.15, 1.3]) {
        update(() {
          scale = value;
          width = value == 1.3 ? 268 : 360;
        });
        await tester.pumpAndSettle();
        final button = find
            .ancestor(of: find.text(l.unread), matching: find.byType(InkWell))
            .first;
        expect(
          tester.getCenter(fill).dx,
          closeTo(tester.getCenter(button).dx, 0.1),
        );
        expect(
          tester.getSize(fill).width,
          closeTo(tester.getSize(button).width, 0.1),
        );
        expect(tester.getRect(fill).right, lessThanOrEqualTo(width));
      }
    },
    variant: desktop,
  );

  testWidgets(
    'narrow chat rows keep status and unread badges without protocol names',
    (tester) async {
      final scheme = defaultTargetPlatform == TargetPlatform.linux
          ? EncryptionScheme.megolm
          : EncryptionScheme.omemo;
      await mount(
        tester,
        largeTextDark(
          SizedBox(
            width: 268,
            child: ChatRow(
              entry: AccountChat(
                account: account,
                chat: Conversation(
                  id: 'bob@example.org',
                  conversationName: 'Bob',
                  lastActivity: DateTime(2025, 12, 31),
                  pinned: true,
                  notifyMode: ChatNotifyMode.never,
                  unreadCount: 128,
                  unreadMentions: 3,
                ),
              ),
              onOpen: () {},
            ),
          ),
        ),
        overrides: [
          conversationEncryptionProvider.overrideWith((_, _) => scheme),
        ],
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.text(scheme.label), findsNothing);
      expect(tester.getSize(find.text('Bob')).width, greaterThan(48));
      expect(
        tester.getCenter(find.text('99+')).dy,
        greaterThan(tester.getCenter(find.text('Bob')).dy),
      );
      expect(find.text('@'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );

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
  testWidgets(
    'mobile chat search opens filters with the current query and keeps compose',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 740);
      addTearDown(tester.view.reset);
      await mount(tester, largeTextDark(const ChatsPage()));
      final l = tester.element(find.byType(ChatsPage)).l10n;
      expect(find.byTooltip(l.newChat), findsOneWidget);
      expect(find.byTooltip(l.moreOptions), findsNothing);
      expect(find.byTooltip(l.pendingRequests), findsNothing);
      expect(find.byTooltip(l.settings), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);

      final field = find.byType(TextField);
      final filters = find.descendant(
        of: field,
        matching: find.byTooltip(l.searchFilters),
      );
      expect(filters, findsOneWidget);
      await tester.enterText(field, 'early');
      await tester.pump();
      expect(find.byTooltip(l.clear), findsOneWidget);
      await tester.tap(filters);
      await tester.pumpAndSettle();
      expect(find.byType(SearchPage), findsOneWidget);
      expect(tester.widget<TextField>(field).controller!.text, 'early');
      expect(find.text(l.filterConversation), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, 'early');
      await tester.tap(find.byTooltip(l.clear));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(filters, findsOneWidget);

      await tester.tap(find.byTooltip(l.newChat));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text(l.newChat), findsOneWidget);
      expect(find.text(l.addContact), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'mobile contacts open pending requests from the toolbar beside compose',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 740);
      addTearDown(tester.view.reset);
      await mount(
        tester,
        const ContactsPage(),
        overrides: [actionablePendingCountProvider.overrideWithValue(3)],
      );
      final l = tester.element(find.byType(ContactsPage)).l10n;
      expect(find.byTooltip(l.newChat), findsOneWidget);
      expect(find.byTooltip(l.moreOptions), findsNothing);
      expect(find.byTooltip(l.searchFilters), findsNothing);
      expect(find.byTooltip(l.settings), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text(l.addContact), findsNothing);
      expect(find.text(l.joinRoom), findsNothing);
      expect(find.text(l.contacts), findsWidgets);

      final requests = find.byTooltip(l.pendingRequests);
      expect(
        find.descendant(of: requests, matching: find.text('3')),
        findsOneWidget,
      );
      await tester.tap(requests);
      await tester.pumpAndSettle();
      expect(find.byType(PendingRequestsPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip(l.newChat));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text(l.newChat), findsOneWidget);
      expect(find.text(l.addContact), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
