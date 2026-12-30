// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/list_cell.dart';

class _CountPaints extends CustomPainter {
  int paints = 0;
  @override
  void paint(Canvas canvas, Size size) {
    paints++;
  }

  @override
  bool shouldRepaint(_CountPaints oldDelegate) => false;
}

void main() {
  for (final desktop in [true, false]) {
    testWidgets(
      'row selection keeps static options, detail and avatars out of ripple repaints',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 960 : 360, 640);
        addTearDown(tester.view.reset);
        final adjacent = _CountPaints();
        final avatar = _CountPaints();
        final detail = _CountPaints();
        var active = false;
        var taps = 0;
        var selected = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: desktop ? AppThemeTokens.dark() : AppThemeTokens.light(),
            home: Scaffold(
              body: Column(
                children: [
                  StatefulBuilder(
                    builder: (context, update) => Column(
                      children: [
                        PickerOption(
                          title: const Text('Switch'),
                          selected: selected,
                          detail: CustomPaint(
                            painter: detail,
                            size: const Size(100, 40),
                          ),
                          onTap: () {
                            taps++;
                            update(() => selected = true);
                          },
                        ),
                        PickerOption(
                          title: CustomPaint(
                            painter: adjacent,
                            child: const Text('Other'),
                          ),
                          selected: false,
                          onTap: () => taps++,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: 1,
                      itemBuilder: (_, i) => StatefulBuilder(
                        builder: (context, update) => ListCell(
                          selected: active,
                          leading: CustomPaint(
                            painter: avatar,
                            size: const Size.square(40),
                          ),
                          title: 'Chat',
                          roundedSelection: true,
                          onTap: () {
                            taps++;
                            update(() => active = true);
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect((adjacent.paints, avatar.paints, detail.paints), (1, 1, 0));
        for (final label in ['Switch', 'Chat']) {
          await tester.tap(find.text(label));
          await tester.pump();
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pumpAndSettle();
        }
        expect(taps, 2);
        expect((adjacent.paints, avatar.paints, detail.paints), (1, 1, 1));
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }
}
