// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

Future<void> doubleTap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 50));
}

void useDesktop(WidgetTester tester) {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('double-clicking text leaves reactions to explicit chip taps', (
    tester,
  ) async {
    useDesktop(tester);
    final reacted = <String>[];
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'hello',
          time: DateTime(2026, 1, 1),
          side: BubbleSide.incoming,
          reactions: const [
            ReactionGroup(emoji: '👍', reactors: {'peer'}, mine: false),
          ],
          onReact: reacted.add,
        ),
      ),
    );
    await doubleTap(tester, find.text('hello'));
    expect(reacted, isEmpty);
    await tester.tap(find.text('👍'));
    expect(reacted, ['👍']);
  });

  testWidgets('a quote jumps immediately and the answer never reacts', (
    tester,
  ) async {
    useDesktop(tester);
    var jumps = 0;
    final reacted = <String>[];
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'Answer',
          time: DateTime(2026),
          side: BubbleSide.incoming,
          replyTo: 'original',
          replyBody: 'Quoted',
          onReplyTap: () => jumps++,
          onReact: reacted.add,
        ),
      ),
    );
    await tester.tap(find.text('Quoted'));
    expect(jumps, 1);
    expect(reacted, isEmpty);
    await doubleTap(tester, find.text('Answer'));
    expect(jumps, 1);
    expect(reacted, isEmpty);
  });
}
