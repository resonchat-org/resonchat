// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/chats_filter_bar.dart';

void main() {
  testWidgets('Chinese filters stay horizontal from the first frame', (
    tester,
  ) async {
    for (final theme in [AppThemeTokens.light(), AppThemeTokens.dark()]) {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: theme,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                textScaler: TextScaler.linear(1.3),
                disableAnimations: true,
              ),
              child: SizedBox(
                width: 268,
                child: ChatsFilterBar(
                  scope: ChatsListScope.messages,
                  onScopeChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      for (final label in ['消息', '未读']) {
        final text = find.text(label);
        final widget = tester.widget<Text>(text);
        expect(widget.maxLines, 1);
        expect(widget.softWrap, isFalse);
        expect(
          tester.getSize(text).width,
          greaterThan(tester.getSize(text).height),
        );
      }
    }
  });
}
