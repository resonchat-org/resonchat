// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Run ./scripts/generate_screenshots.sh from the repository root.
// The row with a messages array in inbox.json is opened in both chat views.
// Message times are local to today unless daysAgo is supplied.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/presence/contact_presence.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/image.dart';
import 'package:resonchat/persistence/account/account_database.dart'
    show AccountDatabase;
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/persistence/media_store_io.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/security/envelope_store_io.dart';
import 'package:resonchat/security/vault.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/overlays/shell_overlay.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/chat/chat_page.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/media/media_attachment.dart';
import 'package:resonchat/ui_features/chat/media/voice_message.dart';
import 'package:resonchat/ui_features/chat/media/voice_playback.dart';
import 'package:resonchat/ui_features/chats/chats_page.dart';
import 'package:resonchat/ui_features/home/home_shell.dart';
import 'package:resonchat/ui_features/home/shell_chrome.dart';

const _xmpp = StoredAccount(
  id: 'alex',
  config: XmppConfig('alex.h@example.org', '', null),
  displayName: 'Alex Hill',
);
const _matrix = StoredAccount(
  id: 'matrix',
  config: MatrixConfig('@alex:example.org'),
  displayName: 'Alex Hill',
);

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);
  final db = AccountDatabase(NativeDatabase.memory());
  @override
  AccountDatabase database(String id) => db;
  @override
  List<StoredAccount> get accounts => const [_xmpp, _matrix];
}

class _Session extends Fake implements AccountSession {
  @override
  StoredAccount get account => _xmpp;
}

class _SilentAudio extends Fake implements VoiceAudioBackend {
  @override
  Stream<Duration> get onPosition => const Stream.empty();
  @override
  Stream<Duration> get onDuration => const Stream.empty();
  @override
  Stream<void> get onComplete => const Stream.empty();
  @override
  Future<void> dispose() async {}
}

class _Timeline extends Fake implements Timeline {
  @override
  Future<bool> olderHistoryExhausted() async => true;
}

class _Chat extends ChatViewModel {
  _Chat(super.chatKey);
  @override
  ChatUiState build() => const ChatUiState();
  @override
  Timeline get timeline => _timeline;
  final _timeline = _Timeline();
  @override
  Future<({String text, RoomRecipient? recipient})?> loadDraft() async => null;
  @override
  Stream<List<StickerPackRecord>> watchStickerPacks() => const Stream.empty();
  @override
  Future<void> markRead(ChatMessage through) async {}
}

typedef _Json = Map<String, dynamic>;

class _Inbox {
  final entries = <AccountChat>[];
  final previews = <String, MessagePreview>{};
  final online = <String>{};
  final messages = <ChatMessage>[];
  late final OpenChatArgs selection;
  late final EncryptionScheme encryption;

  Future<void> load(MediaStore media) async {
    final rows =
        jsonDecode(File('tool/previews/inbox.json').readAsStringSync()) as List;
    final today = DateTime.now();
    DateTime time(_Json item) {
      final parts = (item['at'] as String).split(':').map(int.parse);
      return DateTime(
        today.year,
        today.month,
        today.day - (item['daysAgo'] as int? ?? 0),
        parts.first,
        parts.last,
      );
    }

    for (final row in rows.cast<_Json>()) {
      final String id = row['id'];
      final account = id.startsWith('!') ? _matrix : _xmpp;
      final history = (row['messages'] as List?)?.cast<_Json>();
      final last = history?.last ?? row;
      final entry = AccountChat(
        account: account,
        chat: Conversation(
          id: id,
          conversationName: row['name'],
          lastActivity: time(last),
          pinned: row['pinned'] == true,
          isGroup: row.containsKey('sender'),
          unreadCount: row['unread'] ?? 0,
        ),
      );
      entries.add(entry);
      if (row['online'] == true) online.add(entry.ref.key);
      previews[entry.ref.key] = messagePreview(
        body: last['text'] ?? '',
        own: last['me'] == true,
        senderName: row['sender'] ?? '',
      );
      if (history == null) continue;
      selection = OpenChatArgs(entry.ref.key);
      encryption = account == _matrix
          ? EncryptionScheme.megolm
          : EncryptionScheme.pqOmemo;
      for (final (i, item) in history.indexed) {
        final mine = item['me'] == true;
        final (name, mime) = switch (item) {
          {'image': final String image} => (image, 'image/png'),
          {'voice': true} => ('voice.ogg', 'audio/ogg'),
          _ => ('', ''),
        };
        var path = '';
        if (name.isNotEmpty) {
          // The voice tile only needs a local entry. No audio is played.
          final bytes = mime.startsWith('image/')
              ? await resizedPng(
                  await File('assets/screenshots/$name').readAsBytes(),
                  maxSide: 252,
                )
              : Uint8List(0);
          path = await media.writeBytes(bytes!, name);
        }
        final status = switch ((mine, item['read'])) {
          (false, _) => MessageSendStatus.received,
          (true, false) => MessageSendStatus.sendReceived,
          _ => MessageSendStatus.sendDisplayed,
        };
        messages.add(
          ChatMessage(
            id: '$i',
            conversationId: id,
            sender: mine ? account.userId : id,
            body: item['text'] ?? '',
            mediaName: name,
            mediaMime: mime,
            localPath: path,
            timestamp: time(item),
            security: MessageSecurity.encrypted(encryption),
            incoming: !mine,
            readBy: status == MessageSendStatus.sendDisplayed ? {id} : {},
            sendStatus: status,
          ),
        );
      }
    }
  }
}

Future<void> _fonts() async {
  final dir =
      "${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts";
  const fonts = {
    'Roboto': ['Regular.ttf', 'Medium.ttf', 'Bold.ttf'],
    'MaterialIcons': ['Regular.otf'],
  };
  for (final MapEntry(key: family, value: files) in fonts.entries) {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(
        File('$dir/$family-$file').readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  }
}

Future<void> _save(String name, RenderRepaintBoundary boundary) async {
  final image = await boundary.toImage(pixelRatio: 2);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('assets/screenshots/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}

enum _Screen {
  desktop('desktop'),
  mobileList('mobile-list'),
  mobileChat('mobile-chat');

  const _Screen(this.filename);
  final String filename;

  bool get showsChat => this != mobileList;
  bool get showsList => this != mobileChat;
}

Future<void> _installServices(WidgetTester tester) async {
  final hub = _Hub();
  installAccountHub(hub);
  addTearDown(hub.dispose);
  final prefs = GlobalDatabase(NativeDatabase.memory());
  installGlobalDatabase(prefs);
  addTearDown(hub.db.close);
  addTearDown(prefs.close);
  // Open Drift outside the test clock before widgets subscribe to queries.
  await tester.runAsync(() async {
    await prefs.customSelect('SELECT 1').get();
    await hub.db.customSelect('SELECT 1').get();
  });
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('com.llfbandit.app_links/events'),
    (call) async => null,
  );
}

Widget _previewApp(_Inbox inbox, _Screen screen, GlobalKey capture) {
  final selection = inbox.selection;
  final nav = GlobalKey<NavigatorState>();
  final chrome = ShellChrome();

  final theme = AppThemeTokens.light();
  final route = screen.showsList ? '/chats' : '/chat';
  return ProviderScope(
    overrides: [
      voicePlaybackControllerProvider.overrideWith(
        (ref) => VoicePlaybackController(backend: _SilentAudio()),
      ),
      contactPresenceProvider.overrideWith(
        (ref, key) => Stream.value(
          inbox.online.contains(key)
              ? const ContactPresence(show: PresenceShow.online)
              : null,
        ),
      ),
      hasXmppProvider.overrideWithValue(true),
      accountSessionProvider(_xmpp.id).overrideWithValue(_Session()),
      callEntryProvider.overrideWith((ref, key) => null),
      roomActivityProvider.overrideWith((ref, key) => const Stream.empty()),
      chatsProvider.overrideWith((ref) => Stream.value(inbox.entries)),
      lastMessageProvider.overrideWith(
        (ref, key) => Stream.value(inbox.previews[key]),
      ),
      selectedChatArgsProvider.overrideWith(
        (ref) => screen == _Screen.desktop ? selection : null,
      ),
      messagesProvider(selection.chatKey)
          .overrideWith((ref) => Stream.value(inbox.messages)),
      chatViewModelProvider(selection.chatKey)
          .overrideWith(() => _Chat(selection.chatKey)),
      conversationEncryptionProvider.overrideWith(
        (ref, input) => input.$1 == selection.chatKey ? inbox.encryption : null,
      ),
    ],
    child: RepaintBoundary(
      key: capture,
      child: MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [chrome],
        builder: (context, child) => ShellOverlay(
          child: ShellFrame(chrome: chrome, navigatorKey: nav, child: child!),
        ),
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
          appBarTheme: theme.appBarTheme.copyWith(
            titleTextStyle: theme.appBarTheme.titleTextStyle!.copyWith(
              fontFamily: 'Roboto',
            ),
          ),
        ),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        initialRoute: route,
        routes: {
          route: (_) =>
              screen.showsList ? const HomeShell() : ChatPage(selection),
        },
      ),
    ),
  );
}

// pumpAndSettle only waits for frames. The file read and image decoding
// also need turns on the real event loop before the preview can be captured.
Future<void> _waitForPhoto(WidgetTester tester) async {
  final photo = find.descendant(
    of: find.byType(MediaPreview),
    matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
  );
  final clock = Stopwatch()..start();
  while (photo.evaluate().isEmpty &&
      clock.elapsed < const Duration(seconds: 4)) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  expect(photo, findsOneWidget);
  await tester.pumpAndSettle();
}

void main() {
  late Directory support;
  late _Inbox inbox;
  setUpAll(() async {
    await _fonts();
    support = await Directory.systemTemp.createTemp('resonchat-preview-');
    addTearDown(() => support.delete(recursive: true));
    // This Flutter test lives outside test/ so it can be run separately.
    // ignore: invalid_use_of_visible_for_testing_member
    FlutterSecureStorage.setMockInitialValues({});
    Vault.instance = Vault(NativeEnvelopeStore(directory: () async => support));
    await Vault.instance.initialize();
    inbox = _Inbox();
    await inbox.load(MediaStore(supportDirectory: () async => support));
  });
  for (final screen in _Screen.values) {
    final desktop = screen == _Screen.desktop;
    testWidgets(
      screen.filename,
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 1060 : 388, 788);
        addTearDown(tester.view.reset);
        await _installServices(tester);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => support.path,
        );
        final capture = GlobalKey();
        await tester.pumpWidget(_previewApp(inbox, screen, capture));
        await tester.pumpAndSettle();
        expect(
          find.byType(ChatsPage),
          screen.showsList ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(ChatPage),
          screen.showsChat ? findsOneWidget : findsNothing,
        );
        if (screen.showsChat) {
          expect(find.byType(VoiceMessageTile), findsOneWidget);
          await _waitForPhoto(tester);
          expect(
            find.descendant(
              of: find.byType(ChatPage),
              matching: find.text(inbox.messages.last.body, findRichText: true),
            ),
            findsOneWidget,
          );
        }
        final boundary =
            capture.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() => _save(screen.filename, boundary));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }
}
