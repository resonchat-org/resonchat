// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';

void main() {
  testWidgets(
    'account halo touches the avatar and fades into the row padding',
    (tester) async {
      const avatar = SizedBox.square(dimension: 44);
      Widget ring(bool show) => accountAvatarRing(
        child: avatar,
        accent: const Color(0xff2368ee),
        show: show,
      );
      expect(ring(false), same(avatar));
      final boundary = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: boundary,
              child: SizedBox.square(
                dimension: 64,
                child: Center(child: ring(true)),
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byWidget(avatar)), const Size.square(44));
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await box.toImage();
        final bytes = (await image.toByteData())!;
        image.dispose();
        int alpha(int radius) =>
            bytes.getUint8(4 * (32 * 64 + 32 + radius) + 3);
        expect(alpha(22), greaterThan(240));
        expect(alpha(26), inExclusiveRange(alpha(30), alpha(22)));
        expect(alpha(31), lessThan(25));
      });
    },
  );
}
