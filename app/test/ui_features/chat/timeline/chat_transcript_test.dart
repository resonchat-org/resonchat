// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/chat/timeline/chat_transcript.dart';

void main() {
  testWidgets('jump prioritizes return, then unread, then latest', (
    tester,
  ) async {
    final taps = <String>[];
    for (final (returning, unread, target) in [
      (true, true, 'previous'),
      (false, true, 'unread'),
      (false, false, 'latest'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: returning ? ThemeData.dark() : ThemeData.light(),
          home: Center(
            child: ChatScrollButton(
              returning: returning,
              hasUnreadDivider: unread,
              onReturn: () => taps.add('previous'),
              onUnread: () => taps.add('unread'),
              onLatest: () => taps.add('latest'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('scroll-to-$target')));
    }
    expect(taps, ['previous', 'unread', 'latest']);
  });
}
