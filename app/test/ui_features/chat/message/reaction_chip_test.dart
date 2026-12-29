// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/message/message_bubble.dart';

Widget wrap(Widget child, {bool disableAnimations = false}) => MaterialApp(
  theme: AppThemeTokens.light(),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets('reaction chip animates its count and mine tint', (tester) async {
    const other = ReactionGroup(
      emoji: '👍',
      reactors: {'bob@example.org', 'carol@example.org'},
      mine: false,
    );
    const mine = ReactionGroup(
      emoji: '👍',
      reactors: {'bob@example.org', 'carol@example.org', 'me@example.org'},
      mine: true,
    );

    await tester.pumpWidget(wrap(const ReactionChip(reaction: other)));
    final box = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    expect(box.duration, kMotionFast);
    expect(find.text('2'), findsOneWidget);

    await tester.pumpWidget(wrap(const ReactionChip(reaction: mine)));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    final mineBox = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    final scheme = AppThemeTokens.light().colorScheme;
    final decoration = mineBox.decoration! as BoxDecoration;
    expect(decoration.color, scheme.primaryContainer);
    expect(decoration.border, isNull);
  });

  testWidgets('long-press opens reactor details callback', (tester) async {
    var longPressed = 0;
    await tester.pumpWidget(
      wrap(
        ReactionChip(
          reaction: const ReactionGroup(
            emoji: '👍',
            reactors: {'bob@example.org'},
            mine: false,
          ),
          onLongPress: () => longPressed++,
        ),
      ),
    );
    await tester.longPress(find.byType(ReactionChip));
    expect(longPressed, 1);
  });

  testWidgets('reaction chip respects reduced motion', (tester) async {
    await tester.pumpWidget(
      wrap(
        const ReactionChip(
          reaction: ReactionGroup(
            emoji: '🎉',
            reactors: {'bob@example.org', 'carol@example.org'},
            mine: false,
          ),
        ),
        disableAnimations: true,
      ),
    );
    final box = tester.widget<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    expect(box.duration, Duration.zero);
  });
}
