// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_features/chat/layout/mobile_chat_layout.dart';

void main() {
  testWidgets('transcript and scroll button follow changes to both overlays', (
    tester,
  ) async {
    const button = Key('jump');
    late EdgeInsets padding;
    Future<void> layout(double banner, double composer) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MobileChatLayout(
            topInset: 60,
            top: SizedBox(height: banner),
            bottom: SizedBox(height: composer),
            scrollButton: const SizedBox.square(key: button, dimension: 40),
            transcriptBuilder: (insets) {
              padding = insets;
              return const SizedBox.expand();
            },
          ),
        ),
      );
      await tester.pump();
      expect(padding, EdgeInsets.fromLTRB(0, 60 + banner + 8, 0, composer + 8));
      final bottom = tester.getBottomLeft(find.byType(MobileChatLayout)).dy;
      expect(
        tester.getBottomLeft(find.byKey(button)).dy,
        bottom - composer - 12,
      );
    }

    await layout(48, 56);
    await layout(0, 220);
    await layout(32, 56);
  });
}
