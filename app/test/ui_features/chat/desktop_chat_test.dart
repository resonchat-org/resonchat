// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/chat/desktop_chat.dart';

void main() {
  testWidgets(
    'search and draft survive docking changes and Ctrl+L returns to input',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 600);
      addTearDown(tester.view.reset);
      final input = FocusNode();
      addTearDown(input.dispose);
      var open = false;
      const draft = ValueKey('draft');
      const query = ValueKey('query');
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, update) => DesktopChatFrame(
                panel: open ? const TextField(key: query) : null,
                onSearch: () => update(() => open = true),
                onClosePanel: () => update(() => open = false),
                onFocusInput: input.requestFocus,
                child: TextField(key: draft, focusNode: input),
              ),
            ),
          ),
        ),
      );
      Future<void> shortcut(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byKey(draft), 'draft');
      await shortcut(LogicalKeyboardKey.keyF);
      expect(tester.getSize(find.byKey(draft)).width, 568);
      await tester.enterText(find.byKey(query), 'search');
      tester.view.physicalSize = const Size(540, 600);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(draft)).width, 540);
      expect(find.text('search'), findsOneWidget);
      await shortcut(LogicalKeyboardKey.keyL);
      expect(find.byKey(query), findsNothing);
      expect(find.text('draft'), findsOneWidget);
      expect(input.hasFocus, isTrue);
    },
  );
}
