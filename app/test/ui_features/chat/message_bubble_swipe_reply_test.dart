// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message_bubble.dart';

Widget wrap(Widget child) => MaterialApp(
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets(
    'swiping right past the threshold replies, a short drag does not',
    (tester) async {
      var replies = 0;
      await tester.pumpWidget(
        wrap(
          MessageBubble(
            text: 'swipe me',
            time: DateTime(2026, 1, 1),
            side: BubbleSide.incoming,
            onSwipeReply: () => replies++,
          ),
        ),
      );

      await tester.drag(find.text('swipe me'), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(replies, 1);

      await tester.drag(find.text('swipe me'), const Offset(20, 0));
      await tester.pumpAndSettle();
      expect(replies, 1);
    },
  );

  testWidgets('swipe reply is disabled in selection mode and when retracted', (
    tester,
  ) async {
    var replies = 0;
    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'selected',
          time: DateTime(2026, 1, 1),
          side: BubbleSide.incoming,
          selectionMode: true,
          onTap: () {},
          onSwipeReply: () => replies++,
        ),
      ),
    );
    await tester.drag(find.text('selected'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(replies, 0);

    await tester.pumpWidget(
      wrap(
        MessageBubble(
          text: 'gone',
          time: DateTime(2026, 1, 1),
          side: BubbleSide.incoming,
          retracted: true,
          onSwipeReply: () => replies++,
        ),
      ),
    );
    await tester.drag(find.textContaining('gone'), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(replies, 0);
  });
}
