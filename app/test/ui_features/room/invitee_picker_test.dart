// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/room/invite_member_sheet.dart';
import 'package:resonchat/ui_features/room/room_setup_viewmodel.dart';

class _Setup extends Fake implements RoomSetupViewModel {
  @override
  Future<List<Invitee>> invitees(String id) async => [
    (jid: 'one@test.org', label: 'One'),
    (jid: 'existing@test.org', label: 'Existing'),
  ];
}

void main() {
  for (final desktop in [false, true]) {
    testWidgets(
      'roster and typed addresses share a removable invitation list',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 1000 : 340, 650);
        addTearDown(tester.view.reset);
        final sent = <String>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [roomSetupProvider.overrideWithValue(_Setup())],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: desktop ? AppThemeTokens.dark() : AppThemeTokens.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(1.3),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showInviteMemberSheet(
                      context,
                      accountId: 'a',
                      matrix: desktop,
                      excluded: {'existing@test.org'},
                      invite: (id) async {
                        sent.add(id);
                        return true;
                      },
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Existing'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        await tester.tap(find.text('One'));
        await tester.pumpAndSettle();
        expect(find.byType(InputChip), findsOneWidget);
        tester.widget<InputChip>(find.byType(InputChip)).onDeleted!();
        await tester.pumpAndSettle();
        expect(find.byType(InputChip), findsNothing);
        final ids = desktop
            ? ['@two:test.org', '@three:test.org']
            : ['two@test.org', 'three@test.org'];
        final field = find.byType(TextField);
        await tester.enterText(field, 'invalid');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.byType(InputChip), findsNothing);
        for (final id in [...ids, ids.first]) {
          await tester.enterText(field, id);
          await tester.pumpAndSettle();
          expect(
            tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
            isNull,
          );
          if (id == ids.first) {
            await tester.testTextInput.receiveAction(TextInputAction.done);
          } else {
            await tester.tap(
              find.byTooltip(tester.element(field).l10n.confirmAction),
            );
          }
          await tester.pumpAndSettle();
        }
        expect(find.byType(InputChip), findsNWidgets(2));
        expect(sent, isEmpty);
        await tester.ensureVisible(find.byType(FilledButton));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(sent, ids);
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }
}
