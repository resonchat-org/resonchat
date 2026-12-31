// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/external_input.dart';
import 'package:resonchat/ui_core/navigation/xmpp_share_review.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/chat_ui_state.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';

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

// Any attempt to submit a message instead of opening its composer fails.
class _Session extends Fake implements AccountSession {
  _Session(this.account);
  @override
  final StoredAccount account;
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

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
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
    bool files = false,
    String text = 'original',
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = compact
        ? const Size(340, 580)
        : const Size(1024, 760);
    addTearDown(tester.view.reset);
    hub = _Hub();
    installAccountHub(hub);
    addTearDown(closeAccountHub);
    addTearDown(hub.changes.close);
    addTearDown(hub.rows.close);
    hub.rows.add(hub.accounts.map(_row).toList());
    opened = [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatsProvider.overrideWith((_) => hub.rows.stream)],
        child: MaterialApp(
          theme: compact ? AppThemeTokens.dark() : AppThemeTokens.light(),
          locale: Locale(compact ? 'zh' : 'en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
              disableAnimations: compact,
            ),
            child: child!,
          ),
          home: const Scaffold(body: Text('inbox')),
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
    await _tap(tester, find.text(l.shareMultipleXmpp));
    await _tap(tester, _choice(_home));
    await _tap(tester, _choice(_work));
    await _tap(tester, find.text(l.nextAction));
    expect(find.text(l.shareReviewHint), findsOneWidget);
    expect(opened, isEmpty);
    expect(sharedDraft.value, isNull);
  }

  tearDown(() => sharedDraft.value = null);

  testWidgets('ordinary Matrix share remains single after leaving XMPP mode', (
    tester,
  ) async {
    await mount(tester);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    await _tap(tester, find.text(l.shareMultipleXmpp));
    expect(_choice(_matrix), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, l.nextAction))
          .onPressed,
      isNull,
    );
    await _tap(tester, _choice(_home));
    await _tap(tester, find.text(l.shareMultipleXmpp));
    await _tap(tester, _choice(_matrix));
    expect(opened, [_row(_matrix).ref.key]);
    expect(sharedDraft.value!.source, SharedDraftSource.share);
    expect(sharedDraft.value!.source.requiresEmptyComposer, isFalse);
    expect(sharedDraft.value!.text, 'original');
  }, variant: android);

  testWidgets('select, search and deselect by account, cancel before handoff', (
    tester,
  ) async {
    await mount(tester);
    await _tap(tester, find.text(l.shareMultipleXmpp));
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
    'each explicit tap opens just that account with the edited note and files',
    (tester) async {
      await mount(tester, compact: true, files: true);
      await review(tester);
      expect(find.text(l.shareFilesHint), findsOneWidget);
      expect(find.text('photo1.jpg'), findsOneWidget);
      expect(find.text('photo2.jpg'), findsOneWidget);
      expect(find.text('original'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '我的说明');
      await tester.pumpAndSettle();
      for (final account in [_work, _home]) {
        await _tap(tester, _choice(account));
        final draft = sharedDraft.value!;
        expect(draft.key, _row(account).ref.key);
        expect(find.text(draft.key), findsOneWidget);
        expect(draft.source, SharedDraftSource.xmppShare);
        expect(draft.source.requiresEmptyComposer, isTrue);
        expect(draft.text, '我的说明');
        expect(draft.files.map((f) => f.name), ['photo1.jpg', 'photo2.jpg']);
        expect(await draft.files.last.readAsBytes(), [2]);
        expect(takeComposerPrefill(draft, current: true), same(draft));
        await _back(tester);
        expect(sharedDraft.value, isNull);
        if (account == _work) {
          expect(opened, [_row(_work).ref.key]);
          expect(_choice(_work), findsNothing);
          expect(_choice(_home), findsOneWidget);
          expect(input.busy, isTrue);
        }
      }
      expect(find.byType(XmppShareReview), findsNothing);
      expect(opened, [_row(_work).ref.key, _row(_home).ref.key]);
      expect(input.busy, isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: android,
  );

  testWidgets(
    'blank body cannot proceed; back before restore discards only our handoff',
    (tester) async {
      await mount(tester);
      await review(tester);
      await tester.enterText(find.byType(TextField), '  ');
      await tester.pumpAndSettle();
      expect(tester.widget<ConversationChoice>(_choice(_home)).onTap, isNull);
      await tester.enterText(find.byType(TextField), 'edited\ntext');
      await tester.pumpAndSettle();
      await _tap(tester, _choice(_home));
      expect(sharedDraft.value!.text, 'edited\ntext');
      expect(sharedDraft.value!.files, isEmpty);
      await _back(tester);
      expect(sharedDraft.value, isNull);
      await _tap(tester, _choice(_work));
      const next = SharedDraft(key: 'another', text: 'keep', files: []);
      sharedDraft.value = next;
      await _back(tester);
      expect(sharedDraft.value, same(next));
    },
    variant: android,
  );

  testWidgets(
    'session replacement, lost encryption and missing rows fail closed',
    (tester) async {
      await mount(tester);
      await review(tester);
      hub.active[_home.id] = _Session(_home);
      await _tap(tester, _choice(_home));
      expect(find.text(l.shareTargetUnavailable), findsOneWidget);
      hub.rows.add([_row(_work, canEncrypt: false)]);
      await tester.pumpAndSettle();
      await _tap(tester, _choice(_work));
      expect(opened, isEmpty);
      hub.rows.add([]);
      await tester.pumpAndSettle();
      await _tap(tester, _choice(_work));
      expect(opened, isEmpty);
      expect(sharedDraft.value, isNull);
    },
    variant: android,
  );

  testWidgets('a replacement account runtime does not inherit the selection', (
    tester,
  ) async {
    await mount(tester);
    await review(tester);
    addTearDown(hub.shutdown);
    installAccountHub(_Hub());
    await _tap(tester, _choice(_work));
    expect(opened, isEmpty);
    expect(sharedDraft.value, isNull);
    expect(find.text(l.shareTargetUnavailable), findsOneWidget);
  }, variant: android);

  testWidgets('rapid taps and a disposed input cannot start another handoff', (
    tester,
  ) async {
    await mount(tester);
    await review(tester);
    final first = tester.widget<ConversationChoice>(_choice(_home));
    final second = tester.widget<ConversationChoice>(_choice(_work));
    first.onTap!();
    first.onTap!();
    second.onTap!();
    await tester.pumpAndSettle();
    expect(opened, [_row(_home).ref.key]);
    await _back(tester);
    input.dispose();
    await _tap(tester, _choice(_work));
    expect(sharedDraft.value, isNull);
    expect(opened, [_row(_home).ref.key]);
  }, variant: android);

  testWidgets(
    'an earlier prefill is preserved and a closed session releases its own',
    (tester) async {
      await mount(tester, files: true, text: '');
      await review(tester);
      const earlier = SharedDraft(
        key: 'first',
        text: 'existing',
        files: [],
        source: SharedDraftSource.xmppUri,
      );
      sharedDraft.value = earlier;
      await _tap(tester, _choice(_home));
      expect(find.text(l.composerAlreadyInUse), findsOneWidget);
      expect(opened, isEmpty);
      expect(sharedDraft.value, same(earlier));
      sharedDraft.value = null;
      await _tap(tester, _choice(_work));
      expect(sharedDraft.value!.text, isEmpty);
      expect(sharedDraft.value!.files, hasLength(2));
      hub.active.remove(_work.id);
      hub.changes.add(null);
      await tester.pumpAndSettle();
      expect(sharedDraft.value, isNull);
      await _back(tester);
      await _tap(tester, find.text(l.done));
      expect(opened, [_row(_work).ref.key]);
    },
    variant: android,
  );
}
