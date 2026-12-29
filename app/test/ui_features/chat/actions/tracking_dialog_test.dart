// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_features/chat/actions/tracking_dialog.dart';
import 'package:resonchat/untracker/untracker.dart';

void main() {
  const cleaned = UntrackResult(text: 'clean', changed: true);
  Future<BuildContext> openChat(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Text('home')),
      ),
    );
    unawaited(
      Navigator.of(tester.element(find.text('home'))).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('chat')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.element(find.text('chat'));
  }

  testWidgets('a cancelled lookup cannot close the chat when it finishes', (
    tester,
  ) async {
    final context = await openChat(tester);
    final pending = Completer<UntrackResult>();
    final result = checkTrackedText(context, 'raw', () => pending.future);
    await tester.pumpAndSettle();
    await tester.tap(find.text(context.l10n.cancel));
    pending.complete(cleaned);
    await tester.pumpAndSettle();
    expect(await result, isNull);
    expect(find.text('chat'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('instant lookup replaces progress before the first frame', (
    tester,
  ) async {
    final context = await openChat(tester);
    final result = checkTrackedText(context, 'raw', () async => cleaned);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.text(context.l10n.trackingSendSafely));
    await tester.pumpAndSettle();
    expect(await result, 'clean');
    expect(find.text('chat'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });
}
