// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';

void main() {
  testWidgets('direct chats only offer all messages or mute', (tester) async {
    NotifySettings? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await pickNotifySettings(context, ChatNotifyMode.all);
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
    expect(find.text(l.notifyAllMessages), findsOneWidget);
    expect(find.text(l.notifyOnlyWhenHighlighted), findsNothing);
    expect(find.text(l.notifyStill), findsNothing);
    await tester.tap(find.text(l.notifyNever));
    await tester.pumpAndSettle();
    expect(result?.mode, ChatNotifyMode.never);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'group notifications retain missing members and save selected senders (dark: $dark)',
      (tester) async {
        NotifySettings? result;
        await tester.binding.setSurfaceSize(
          dark ? const Size(360, 640) : const Size(960, 720),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppThemeTokens.dark() : AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(dark ? 1.3 : 1)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await pickNotifySettings(
                      context,
                      ChatNotifyMode.all,
                      except: {'@old:test'},
                      loadPeople: () async => const [
                        (
                          key: '@alice:test',
                          nick: 'Alice',
                          address: '@alice:test',
                        ),
                      ],
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final l = tester.element(find.text('Alice')).l10n;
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
}
