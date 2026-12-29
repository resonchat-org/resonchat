// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';

void main() {
  NotifySettings? result;
  Future<AppLocalizations> open(
    WidgetTester tester, {
    Future<List<NotifyPerson>> Function()? loadPeople,
    bool compact = false,
  }) async {
    result = null;
    await tester.binding.setSurfaceSize(
      compact ? const Size(360, 640) : const Size(960, 720),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: compact ? AppThemeTokens.dark() : AppThemeTokens.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(compact ? 1.3 : 1)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await pickNotifySettings(
                  context,
                  ChatNotifyMode.all,
                  except: loadPeople == null ? const {} : {'@old:test'},
                  loadPeople: loadPeople,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    final l = tester.element(find.text('open')).l10n;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return l;
  }

  testWidgets('direct chats only offer all messages or mute', (tester) async {
    final l = await open(tester);
    expect(find.text(l.notifyAllMessages), findsOneWidget);
    expect(find.text(l.notifyOnlyWhenHighlighted), findsNothing);
    expect(find.text(l.notifyStill), findsNothing);
    await tester.tap(find.text(l.notifyNever));
    await tester.pumpAndSettle();
    expect(result?.mode, ChatNotifyMode.never);
  });

  const members = [(key: '@alice:test', nick: 'Alice', address: '@alice:test')];

  testWidgets('failed member lookup retries only when exceptions are enabled', (
    tester,
  ) async {
    var attempts = 0;
    final l = await open(
      tester,
      loadPeople: () async {
        if (++attempts == 1) throw StateError('offline');
        return members;
      },
    );
    final retry = find.widgetWithText(TextButton, l.retry);
    expect(tester.widget<TextButton>(retry).onPressed, isNull);
    await tester.tap(find.text(l.notifyNever));
    await tester.pumpAndSettle();
    expect(attempts, 1);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Alice'), findsOneWidget);
  });

  testWidgets(
    'group notifications retain missing members and save selected senders',
    (tester) async {
      final l = await open(
        tester,
        compact: true,
        loadPeople: () async => members,
      );
      expect(find.text('@old:test'), findsOneWidget);
      CheckboxListTile alice() => tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Alice'),
      );
      expect(alice().onChanged, isNull);
      await tester.tap(find.text(l.notifyNever));
      await tester.pumpAndSettle();
      expect(alice().onChanged, isNotNull);
      await tester.ensureVisible(find.text('Alice'));
      await tester.tap(find.text('Alice'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(l.save));
      await tester.tap(find.text(l.save));
      await tester.pumpAndSettle();
      expect(result?.mode, ChatNotifyMode.never);
      expect(result?.except, {'@alice:test', '@old:test'});
    },
  );
}
