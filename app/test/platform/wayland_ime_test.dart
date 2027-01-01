// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/platform/wayland_ime.dart';

const _channel = BasicMessageChannel<Object?>(
  'org.resonchat.resonchat/wayland_ime',
  StandardMessageCodec(),
);

Future<List<Int32List>> _track(
  WidgetTester tester, {
  bool enabled = true,
}) async {
  final updates = <Int32List>[];
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(_channel, (
    message,
  ) async {
    updates.add(message! as Int32List);
    return enabled ? true : null;
  });
  final ime = WaylandIme();
  addTearDown(ime.dispose);
  await ime.start();
  expect(updates.single, isEmpty);
  return updates..clear();
}

void main() {
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);
  testWidgets(
    'reports the focused caret before preedit, across edits and focus changes',
    (tester) async {
      final updates = await _track(tester);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1800, 1200);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const TextField(),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(left: 320, bottom: 32),
                  child: TextField(controller: controller, maxLines: 3),
                ),
              ],
            ),
          ),
        ),
      );
      final fields = find.byType(EditableText);
      await tester.showKeyboard(fields.last);
      await tester.pumpAndSettle();
      final first = updates.last;
      expect(first[0], tester.view.viewId);
      expect(first[1], 320);
      expect(first[2], inInclusiveRange(400, 560));
      expect(first[3], greaterThan(0));
      expect(first[4], greaterThan(0));

      await tester.enterText(fields.last, '你好\nworld');
      await tester.pumpAndSettle();
      expect(updates.last[1], greaterThan(first[1]));
      expect(updates.last[2], greaterThan(first[2]));
      controller.selection = const TextSelection.collapsed(offset: 0);
      await tester.pump();
      final render = tester
          .state<EditableTextState>(fields.last)
          .renderEditable;
      final caret = render.getLocalRectForCaret(controller.selection.extent);
      final origin = render.localToGlobal(caret.topLeft);
      expect(updates.last[1], origin.dx.round());
      expect(updates.last[2], origin.dy.round());

      await tester.showKeyboard(fields.first);
      await tester.pumpAndSettle();
      expect(updates.last[1], lessThan(first[1]));
      expect(updates.last[2], lessThan(first[2]));
      updates.clear();
      controller.clear();
      await tester.pump();
      expect(updates, isEmpty);

      primaryFocus!.unfocus();
      await tester.pumpAndSettle();
      expect(updates.single, isEmpty);
      await tester.showKeyboard(fields.first);
      await tester.pumpAndSettle();
      expect(updates.last, isNotEmpty);
    },
    variant: linux,
  );

  testWidgets(
    'tracks a moving field at large text scale without disturbing composition',
    (tester) async {
      final updates = await _track(tester);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final offset = ValueNotifier(Offset.zero);
      addTearDown(offset.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: offset,
                builder: (_, value, child) =>
                    Transform.translate(offset: value, child: child),
                child: TextField(controller: controller),
              ),
            ),
          ),
        ),
      );
      await tester.showKeyboard(find.byType(EditableText));
      const composing = TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pumpAndSettle();
      final start = updates.last;
      offset.value = const Offset(50, 100);
      await tester.pump();
      expect(updates.last[1], start[1] + 50);
      expect(updates.last[2], start[2] + 100);
      expect(controller.value, composing);
      updates.clear();
      await tester.pump(const Duration(milliseconds: 600));
      expect(updates, isEmpty);
    },
    variant: linux,
  );

  testWidgets(
    'a Linux runner without the Wayland channel keeps normal text input',
    (tester) async {
      final updates = await _track(tester, enabled: false);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: TextField())),
      );
      await tester.enterText(find.byType(TextField), 'abc');
      await tester.pumpAndSettle();
      expect(find.text('abc'), findsOneWidget);
      expect(updates, isEmpty);
    },
    variant: linux,
  );
}
