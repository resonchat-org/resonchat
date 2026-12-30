// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/overlays/anchored_panel.dart';

void main() {
  testWidgets(
    'panel flips and paints its tip toward the trigger on each edge',
    (tester) async {
      const body = ValueKey('body');
      for (final (center, tip, side) in const [
        (Offset(400, 60), Offset(100, -4), false),
        (Offset(400, 540), Offset(100, 104), false),
        (Offset(60, 300), Offset(-4, 50), true),
        (Offset(740, 300), Offset(204, 50), true),
      ]) {
        final target = Rect.fromCenter(center: center, width: 40, height: 40);
        await tester.pumpWidget(
          MaterialApp(
            home: AnchoredPanel(
              animation: kAlwaysCompleteAnimation,
              anchor: target,
              preferSide: side,
              width: 200,
              child: const SizedBox(key: body, height: 100),
            ),
          ),
        );
        final rect = tester.getRect(find.byKey(body));
        expect(rect.overlaps(target), isFalse);
        expect((rect.topLeft + tip - center).distance, closeTo(28, .01));
        final bubble = find.byType(MenuBubble);
        final material = find
            .descendant(of: bubble, matching: find.byType(Material))
            .first;
        final surface = tester.widget<Material>(material);
        final bounds = tester.getRect(material);
        final shape = surface.shape!.getOuterPath(bounds);
        final point = rect.topLeft + tip;
        expect(shape.contains(point), isTrue);
        expect(
          shape.contains(
            point + (side ? const Offset(0, 12) : const Offset(12, 0)),
          ),
          isFalse,
        );
      }
    },
  );

  testWidgets('pointer menu stays beside the pointer and flips above', (
    tester,
  ) async {
    const body = ValueKey('pointer-menu');
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: AnchoredPanel(
            animation: kAlwaysCompleteAnimation,
            anchor: const Rect.fromLTWH(300, 540, 1, 1),
            width: 180,
            preferBelow: true,
            gap: 5,
            card: false,
            child: const SizedBox(key: body, width: 180, height: 200),
          ),
        ),
      ),
    );
    final rect = tester.getRect(find.byKey(body));
    expect(rect.bottom, lessThanOrEqualTo(540));
    expect(rect.bottom, greaterThan(500));
    expect(rect.left, closeTo(210.5, 10));
  });
}
