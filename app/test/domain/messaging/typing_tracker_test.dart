// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/typing.dart';

void main() {
  testWidgets('quick sends and cancelled starts produce no traffic', (
    tester,
  ) async {
    final sent = <TypingState>[];
    final typing = ComposerTyping((state) async => sent.add(state), () => null);
    typing.input();
    await tester.pump(const Duration(milliseconds: 200));
    await typing.stop();
    typing.input();
    typing.cancel();
    await tester.pump(const Duration(seconds: 30));
    expect(sent, isEmpty);
  });

  for (final renew in [false, true]) {
    testWidgets('one composing burst, lease renewal $renew and one stop', (
      tester,
    ) async {
      final sent = <TypingState>[];
      final typing = ComposerTyping(
        (state) async => sent.add(state),
        () => renew ? const Duration(seconds: 20) : null,
      );
      for (var i = 0; i < 22; i++) {
        typing.input();
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump(const Duration(seconds: 8));
      await typing.stop();
      expect(sent, [
        TypingState.composing,
        if (renew) TypingState.composing,
        TypingState.paused,
      ]);
      typing.input();
      await tester.pump(const Duration(seconds: 1));
      await typing.stop();
      await tester.pump(const Duration(seconds: 30));
      expect(sent.last, TypingState.inactive);
      expect(sent.length, renew ? 5 : 4);
    });
  }

  const interval = Duration(seconds: 12);

  testWidgets('refresh extends expiry for the inbox and a newly opened chat', (
    tester,
  ) async {
    final tracker = TypingTracker(interval);
    final inbox = <TypingState>[], chat = <TypingState>[];
    tracker.watch('!A').listen(inbox.add);
    tracker.apply('!A', TypingState.composing);
    await tester.pump(const Duration(seconds: 8));
    tracker.watch('!A').listen(chat.add);
    tracker.apply('!A', TypingState.composing);
    tracker.apply('!a', TypingState.paused);
    await tester.pump(const Duration(seconds: 5));
    expect(inbox, [TypingState.inactive, TypingState.composing]);
    expect(chat, [TypingState.composing]);
    await tester.pump(const Duration(seconds: 7));
    expect(chat.last, TypingState.inactive);
    expect(inbox.last, TypingState.inactive);
    await tracker.close();
  });

  testWidgets(
    'disconnect resets active chats without stale expiry after reconnect',
    (tester) async {
      final tracker = TypingTracker(interval);
      final states = <TypingState>[];
      tracker.watch('peer').listen(states.add);
      tracker.apply('peer', TypingState.paused);
      await tester.pump(const Duration(seconds: 8));
      tracker.clear();
      tracker.apply('peer', TypingState.composing);
      await tester.pump(const Duration(seconds: 5));
      expect(states, [
        TypingState.inactive,
        TypingState.paused,
        TypingState.inactive,
        TypingState.composing,
      ]);
      tracker.apply('peer', TypingState.inactive);
      await tester.pump(interval);
      expect(states.last, TypingState.inactive);
      expect(states.length, 5);
      await tracker.close();
    },
  );
}
