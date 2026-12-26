// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message_bubble.dart';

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
  testWidgets('double-tap sends the quick reaction once on desktop', (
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
          quickReaction: '👍',
          onReact: reacted.add,
        ),
      ),
    );
    await doubleTap(tester, find.text('hello'));
    expect(reacted, ['👍']);
  });

  testWidgets('double-tap is ignored while selecting or already reacted', (
    tester,
  ) async {
    useDesktop(tester);
    final reacted = <String>[];
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'mine',
          time: DateTime(2026, 1, 1),
          side: BubbleSide.outgoing,
          quickReaction: '👍',
          onReact: reacted.add,
          reactions: const [
            ReactionGroup(emoji: '👍', reactors: {'me'}, mine: true),
          ],
        ),
      ),
    );
    await doubleTap(tester, find.text('mine'));
    expect(reacted, isEmpty);

    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'selecting',
          time: DateTime(2026, 1, 1),
          side: BubbleSide.outgoing,
          selectionMode: true,
          quickReaction: '👍',
          onReact: reacted.add,
          onTap: () {},
        ),
      ),
    );
    await doubleTap(tester, find.text('selecting'));
    expect(reacted, isEmpty);
  });
}
