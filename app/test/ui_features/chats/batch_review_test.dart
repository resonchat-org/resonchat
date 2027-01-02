// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/batch_submission.dart';
import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/external_input.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/batch_review.dart';
import 'package:resonchat/ui_features/chats/chats_page.dart';

const _home = StoredAccount(
  id: 'home',
  config: XmppConfig('home@example.org', '', null),
);
const _work = StoredAccount(
  id: 'work',
  config: XmppConfig('work@example.org', '', null),
);
const _matrix = StoredAccount(
  id: 'matrix',
  config: MatrixConfig('@me:matrix.org'),
);

AccountChat _row(StoredAccount account, {bool canEncrypt = true}) =>
    AccountChat(
      account: account,
      chat: Conversation(
        id: account == _matrix ? '!room:matrix.org' : 'bob@example.org',
        conversationName: account == _matrix ? 'Matrix room' : 'Bob',
        lastActivity: DateTime(2026),
        canEncrypt: canEncrypt,
      ),
    );

class _Outbox extends Fake implements Outbox {
  final submitted = <OutgoingContent>[];
  bool fail = false;
  bool queued = false;
  @override
  Future<SubmissionResult> submit(
    String id,
    OutgoingContent content,
    AppLocalizations l, {
    ThreadTarget? thread,
    ChatReplyTarget? reply,
    String? privateRecipient,
    SendConfirmation? confirm,
    UploadProgress? progress,
    bool? expectedEncryption,
  }) async {
    expect(confirm, isNotNull);
    expect(expectedEncryption, isNotNull);
    if (fail && content is AttachmentContent) {
      return const Rejected('failed file');
    }
    submitted.add(content);
    return Accepted((
      accountId: 'a',
      conversationId: id,
      token: 't',
    ), queued: queued);
  }
}

class _Conversations extends Fake implements ConversationService {
  bool encrypted = true;
  @override
  Future<bool?> sendsEncrypted(String id) async => encrypted;
}

class _Session extends Fake implements AccountSession {
  _Session(this.account);
  @override
  final StoredAccount account;
  @override
  final _Outbox outbox = _Outbox();
  @override
  final _Conversations conversations = _Conversations();
}

class _Hub extends AccountHub {
  _Hub() : super(protocols: []);
  final active = {
    for (final a in [_home, _work, _matrix]) a.id: _Session(a),
  };
  final changes = StreamController<void>.broadcast();
  final rows = StreamController<List<AccountChat>>();
  @override
  List<StoredAccount> get accounts => [
    for (final s in active.values) s.account,
  ];
  @override
  AccountSession? session(String id) => active[id];
  @override
  Stream<void> get sessionChanges => changes.stream;
}

Finder _choice(StoredAccount account) =>
    find.byKey(ValueKey(_row(account).ref));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  late _Hub hub;
  late ExternalInput input;
  late AppLocalizations l;
  late List<String> opened;

  Future<void> mount(
    WidgetTester tester, {
    bool compact = false,
    bool inbox = false,
    bool files = false,
    String text = 'original',
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = compact
        ? const Size(340, 580)
        : const Size(1024, 760);
    addTearDown(tester.view.reset);
    installGlobalDatabase(GlobalDatabase(NativeDatabase.memory()));
    addTearDown(closeGlobalDatabase);
    hub = _Hub();
    installAccountHub(hub);
    addTearDown(closeAccountHub);
    addTearDown(hub.changes.close);
    addTearDown(hub.rows.close);
    hub.rows.add(hub.accounts.map(_row).toList());
    opened = [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          chatsProvider.overrideWith((_) => hub.rows.stream),
          if (inbox) accountSessionProvider.overrideWith((ref, id) => null),
        ],
        child: MaterialApp(
          theme: compact ? AppThemeTokens.dark() : AppThemeTokens.light(),
          locale: Locale(compact ? 'zh' : 'en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(inbox ? 2 : 1.3),
              disableAnimations: compact,
            ),
            child: child!,
          ),
          home: inbox ? const ChatsPage() : const Scaffold(body: Text('inbox')),
          onGenerateRoute: (settings) {
            expect(settings.name, '/chat');
            final args = settings.arguments as OpenChatArgs;
            opened.add(args.chatKey);
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => Scaffold(body: Text(args.chatKey)),
            );
          },
        ),
      ),
    );
    if (inbox) {
      await tester.pumpAndSettle();
      l = tester.element(find.byType(ChatsPage)).l10n;
      return;
    }
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('com.llfbandit.app_links/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      expect(call.method, 'take');
      return {
        'text': text,
        'files': [
          if (files)
            for (final i in [1, 2])
              {
                'name': 'photo$i.jpg',
                'bytes': Uint8List.fromList([i]),
              },
        ],
      };
    });
    final context = tester.element(find.text('inbox'));
    l = context.l10n;
    input = ExternalInput(context);
    addTearDown(input.dispose);
    await tester.pumpAndSettle();
  }

  Future<void> review(WidgetTester tester) async {
    await _tap(tester, find.text(l.shareMultiple));
    await _tap(tester, _choice(_home));
    await _tap(tester, _choice(_work));
    await _tap(tester, find.text(l.nextAction));
    expect(find.text(l.shareReviewHint), findsOneWidget);
    expect(opened, isEmpty);
    expect(sharedDraft.value, isNull);
  }

  tearDown(() => sharedDraft.value = null);

  testWidgets(
    'ordinary Matrix share remains single after leaving multi-select',
    (tester) async {
      await mount(tester);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await _tap(tester, find.text(l.shareMultiple));
      expect(_choice(_matrix), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, l.nextAction),
            )
            .onPressed,
        isNull,
      );
      await _tap(tester, _choice(_home));
      await _tap(tester, find.text(l.shareMultiple));
      await _tap(tester, _choice(_matrix));
      expect(opened, [_row(_matrix).ref.key]);
      expect(sharedDraft.value!.source, SharedDraftSource.share);
      expect(sharedDraft.value!.source.requiresEmptyComposer, isFalse);
      expect(sharedDraft.value!.text, 'original');
    },
    variant: android,
  );

  testWidgets('select, search and deselect by account, cancel before handoff', (
    tester,
  ) async {
    await mount(tester);
    await _tap(tester, find.text(l.shareMultiple));
    await _tap(tester, _choice(_home));
    await tester.enterText(find.byType(TextField), ' work ');
    await tester.pumpAndSettle();
    expect(_choice(_home), findsNothing);
    await _tap(tester, _choice(_work));
    expect(find.text(l.selectedCount(2)), findsOneWidget);
    await _tap(tester, find.byTooltip(l.clear));
    expect(find.byIcon(Icons.check_box), findsNWidgets(2));
    expect(tester.getSemantics(_choice(_home)), isSemantics(isChecked: true));
    await _tap(tester, _choice(_home));
    expect(find.text(l.selectedCount(1)), findsOneWidget);
    expect(tester.getSemantics(_choice(_home)), isSemantics(isChecked: false));
    await _tap(tester, find.text(l.nextAction));
    expect(_choice(_home), findsNothing);
    expect(_choice(_work), findsOneWidget);
    await _tap(tester, find.text(l.cancel));
    expect(opened, isEmpty);
    expect(input.busy, isFalse);
    expect(sharedDraft.value, isNull);
  }, variant: android);

  testWidgets(
    'mixed share confirms before sending and retries only unaccepted files',
    (tester) async {
      await mount(tester, files: true, compact: true);
      final first = hub.active[_home.id]!.outbox..queued = true;
      final second = hub.active[_matrix.id]!.outbox..fail = true;
      hub.active[_matrix.id]!.conversations.encrypted = false;
      await _tap(tester, find.text(l.shareMultiple));
      await _tap(tester, _choice(_home));
      await _tap(tester, _choice(_matrix));
      await _tap(tester, find.text(l.nextAction));
      await tester.enterText(find.byType(TextField), '我的说明');
      await _tap(tester, find.text(l.nextAction));
      expect(find.text(l.batchConfirm), findsOneWidget);
      expect(first.submitted, isEmpty);
      expect(second.submitted, isEmpty);
      await _tap(tester, find.text(l.batchSend(2)));
      expect(first.submitted, hasLength(3));
      expect((first.submitted.first as TextContent).text, '我的说明');
      expect((first.submitted.last as AttachmentContent).bytes, [2]);
      expect(second.submitted, hasLength(1));
      expect(find.text(l.batchQueued), findsOneWidget);
      second.fail = false;
      await _tap(tester, find.text(l.batchRetry));
      expect(first.submitted, hasLength(3));
      expect(second.submitted, hasLength(3));
      expect(second.submitted.whereType<TextContent>(), hasLength(1));
      expect(find.text(l.batchRetry), findsNothing);
      await _tap(tester, find.text(l.done));
      expect(input.busy, isFalse);
      expect(opened, isEmpty);
    },
    variant: android,
  );

  testWidgets(
    'empty message, stale sessions and encryption downgrade cannot send',
    (tester) async {
      await mount(tester);
      await review(tester);
      await tester.enterText(find.byType(TextField), '  ');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, l.nextAction),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), 'new');
      await _tap(tester, find.text(l.nextAction));
      final old = hub.active[_home.id]!;
      hub.active[_home.id] = _Session(_home);
      hub.active[_work.id]!.conversations.encrypted = false;
      await _tap(tester, find.text(l.batchSend(2)));
      expect(old.outbox.submitted, isEmpty);
      for (final s in hub.active.values) {
        expect(s.outbox.submitted, isEmpty);
      }
      expect(find.text(l.shareTargetUnavailable), findsNWidgets(2));
    },
    variant: android,
  );

  testWidgets(
    'forward review deduplicates recipients and never repeats a partial forward',
    (tester) async {
      await mount(tester);
      await _tap(tester, find.text(l.cancel));
      final ctx = tester.element(find.text('inbox'));
      final home = (row: _row(_home), session: hub.active[_home.id]!);
      final work = (row: _row(_work), session: hub.active[_work.id]!);
      final attempts = <String>[];
      final result = forwardSelection(
        ctx,
        (single: null, multiple: [home, home, work]),
        preview: 'test',
        forward: (_, key) async {
          attempts.add(key);
          if (key == home.row.ref.key) {
            return const BatchResult(BatchStatus.partial);
          }
          return BatchResult(
            attempts.length == 2 ? BatchStatus.failed : BatchStatus.submitted,
          );
        },
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text(l.batchSend(2)));
      await _tap(tester, find.text(l.batchRetry));
      expect(attempts, [home.row.ref.key, work.row.ref.key, work.row.ref.key]);
      await _tap(tester, find.text(l.done));
      expect(await result, isFalse);
    },
    variant: android,
  );

  testWidgets(
    'cancelling stops the next chat without repeating the accepted text',
    (tester) async {
      await mount(tester);
      await review(tester);
      await _tap(tester, find.text(l.nextAction));
      await tester.tap(find.text(l.batchSend(2)));
      await tester.pump();
      expect(hub.active[_home.id]!.outbox.submitted, hasLength(1));
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      expect(hub.active[_work.id]!.outbox.submitted, isEmpty);
      expect(find.text(l.batchCancelled), findsOneWidget);
      expect(find.text(l.batchRetry), findsNothing);
    },
    variant: android,
  );

  testWidgets('stopping a batch still allows retry of earlier failures', (
    tester,
  ) async {
    await mount(tester);
    await review(tester);
    await _tap(tester, find.text(l.nextAction));
    final home = hub.active[_home.id]!;
    home.conversations.encrypted = false;
    await tester.tap(find.text(l.batchSend(2)));
    await tester.pump();
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    expect(find.text(l.batchCancelled), findsOneWidget);
    home.conversations.encrypted = true;
    await _tap(tester, find.text(l.batchRetry));
    expect(home.outbox.submitted, hasLength(1));
    expect(hub.active[_work.id]!.outbox.submitted, isEmpty);
    expect(find.text(l.batchRetry), findsNothing);
  }, variant: android);

  testWidgets('disposed input cannot start a submission', (tester) async {
    await mount(tester);
    await review(tester);
    await _tap(tester, find.text(l.nextAction));
    input.dispose();
    await _tap(tester, find.text(l.batchSend(2)));
    expect(hub.active.values.every((s) => s.outbox.submitted.isEmpty), isTrue);
  }, variant: android);

  for (final compact in [true, false]) {
    testWidgets(
      'chat list selection broadcasts without opening chats, compact=$compact',
      (tester) async {
        await mount(tester, compact: compact, inbox: true);
        if (compact) {
          await tester.longPress(find.text('Bob').first);
        } else {
          await tester.tap(
            find.text('Bob').first,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(l.select));
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('Matrix room'));
        await tester.pumpAndSettle();
        expect(find.text(l.selectedCount(2)), findsOneWidget);
        await _tap(tester, find.byTooltip(l.broadcastMessage));
        await tester.enterText(find.byType(TextField).last, 'broadcast');
        await _tap(tester, find.text(l.nextAction));
        await _tap(tester, find.text(l.batchSend(2)));
        expect(hub.active[_home.id]!.outbox.submitted, hasLength(1));
        expect(hub.active[_work.id]!.outbox.submitted, isEmpty);
        expect(hub.active[_matrix.id]!.outbox.submitted, hasLength(1));
        await _tap(tester, find.text(l.done));
        expect(find.byTooltip(l.broadcastMessage), findsNothing);
        expect(opened, isEmpty);
      },
      variant: compact
          ? android
          : TargetPlatformVariant.only(TargetPlatform.linux),
    );
  }
}
