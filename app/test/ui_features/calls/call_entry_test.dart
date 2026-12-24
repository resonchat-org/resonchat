// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/call_history.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/calls/call_button.dart';
import 'package:resonchat/ui_features/calls/call_history_tile.dart';

class _Session extends Fake implements AccountSession {
  @override
  final _Service calls = _Service();
}

class _Service extends Fake implements CallService {
  bool active = false;
  bool allowed = true;
  @override
  bool supportsVideo = false;
  final starts = <(String, bool)>[];
  @override
  bool ongoing(String conversationId) => active;
  @override
  bool canCall(String conversationId) => allowed;
  @override
  bool canCallWhenEnabled(String conversationId) => allowed;
  @override
  Future<CallSession> startCall(
    String conversationId, {
    bool video = false,
  }) async {
    starts.add((conversationId, video));
    return _SessionCall();
  }
}

class _SessionCall extends Fake implements CallSession {}

void main() {
  const chat = ChatRef(accountId: 'a', conversationId: 'room');
  late _Session session;
  late PrefsDatabase prefs;
  setUp(() {
    session = _Session();
    prefs = PrefsDatabase(NativeDatabase.memory());
  });
  tearDown(() async {
    calls.configure(false, false);
    await prefs.close();
  });

  Widget app({bool group = false, ChatRef target = chat}) => ProviderScope(
    overrides: [
      prefsDatabaseProvider.overrideWithValue(prefs),
      accountSessionProvider.overrideWith(
        (ref, id) => id == 'a' ? session : null,
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: Column(
          children: [
            CallButton(target, group: group),
            if (group) CallButton.groupBanner(target),
            CallButton.profile(target, group: group),
            CallHistoryTile(
              CallHistoryEntry(
                id: 'old',
                date: DateTime(2026),
                incoming: true,
                video: false,
              ),
              chatKey: target.key,
              group: group,
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('switching accounts never reuses permissions for the same room', (
    tester,
  ) async {
    calls.configure(true, false);
    await tester.pumpWidget(app());
    expect(find.byType(ActionChip), findsOneWidget);
    await tester.pumpWidget(
      app(
        target: const ChatRef(accountId: 'b', conversationId: 'room'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(ListTile), findsNothing);
    expect(session.calls.starts, isEmpty);
  });

  testWidgets(
    'disabled calls can be enabled from the entry and blocked hides it',
    (tester) async {
      await tester.pumpWidget(app());
      expect(find.byType(ActionChip), findsOneWidget);
      expect(find.byType(IconButton), findsOneWidget);
      await tester.tap(find.byType(ActionChip));
      await tester.pumpAndSettle();
      expect(calls.enabled, isTrue);
      expect(find.byIcon(Icons.videocam), findsNothing);
      await tester.tap(find.text('Voice call').last);
      await tester.pumpAndSettle();
      expect(session.calls.starts, [('room', false)]);
      expect((await prefs.callPolicy()).$1, isTrue);
      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(session.calls.starts, [('room', false), ('room', false)]);
      session.calls.allowed = false;
      calls.refreshEntries();
      await tester.pumpAndSettle();
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byType(ListTile), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    },
  );

  testWidgets('an open picker cannot dial across a policy change', (
    tester,
  ) async {
    calls.configure(true, false);
    session.calls.supportsVideo = true;
    await tester.pumpWidget(app());
    await tester.tap(find.text('Voice or video call'));
    await tester.pumpAndSettle();
    calls.configure(false, false);
    calls.configure(true, false);
    await tester.tap(find.text('Video call'));
    await tester.pumpAndSettle();
    expect(session.calls.starts, isEmpty);
  });

  testWidgets(
    'room controls switch from start to join and reject stale joins',
    (tester) async {
      session.calls.supportsVideo = true;
      calls.configure(true, false);
      await tester.pumpWidget(app(group: true));
      expect(find.byIcon(Icons.groups_outlined), findsNWidgets(2));
      session.calls.active = true;
      calls.refreshEntries();
      await tester.pumpAndSettle();
      expect(find.text('Call in progress'), findsOneWidget);
      expect(find.byIcon(Icons.groups_outlined), findsNothing);
      await tester.tap(find.text('Call in progress'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Join with video'));
      await tester.pumpAndSettle();
      expect(session.calls.starts, [('room', true)]);
      await tester.tap(find.text('Join group call').last);
      await tester.pumpAndSettle();
      session.calls.active = false;
      await tester.tap(find.text('Join with audio'));
      await tester.pumpAndSettle();
      expect(session.calls.starts, hasLength(1));
      expect(find.byIcon(Icons.groups_outlined), findsNWidgets(2));
    },
  );

  testWidgets('call history chips keep vertical spacing between rows', (
    tester,
  ) async {
    calls.configure(true, false);
    await tester.pumpWidget(app());
    expect(
      find.descendant(
        of: find.byType(CallHistoryTile),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Padding &&
              widget.padding == const EdgeInsets.symmetric(vertical: 4),
        ),
      ),
      findsOneWidget,
    );
  });
}
