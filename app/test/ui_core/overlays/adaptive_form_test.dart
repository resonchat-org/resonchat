// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_features/contacts/contacts_page.dart';
import 'package:resonchat/ui_features/room/create_group_sheet.dart';
import 'package:resonchat/ui_features/room/join_room_sheet.dart';

void main() {
  for (final desktop in [false, true]) {
    final variant = TargetPlatformVariant.only(
      desktop ? TargetPlatform.linux : TargetPlatform.android,
    );
    final host = desktop ? Dialog : BottomSheet;
    testWidgets('add contact, join and create group have the same $host host', (
      tester,
    ) async {
      final hub = AccountHub(protocols: []);
      installAccountHub(hub);
      addTearDown(hub.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(desktop ? 900 : 1080, 740);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: ContactsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final ctx = tester.element(find.byType(ContactsPage));
      final l = ctx.l10n;
      for (final title in [l.addContact, l.joinRoom, l.createPrivateGroup]) {
        if (title == l.addContact) {
          if (desktop) {
            await tester.tap(find.text(title).first);
          } else {
            await tester.tap(find.byTooltip(l.newChat));
            await tester.pumpAndSettle();
            await tester.tap(find.text(l.addContact).last);
          }
        } else if (title == l.joinRoom) {
          showJoinRoomSheet(ctx);
        } else {
          showCreatePrivateGroupSheet(ctx);
        }
        await tester.pumpAndSettle();
        expect(find.byType(host), findsOneWidget);
        final dialog = find.byType(AdaptiveDialog);
        expect(tester.getSize(dialog).width, desktop ? 420 : 560);
        expect(
          find.descendant(of: dialog, matching: find.text(title)),
          findsWidgets,
        );
        if (desktop) {
          expect(tester.getCenter(dialog), const Offset(450, 370));
          await tester.tap(find.byTooltip(l.close));
        } else {
          expect(tester.getBottomLeft(dialog).dy, 740);
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(find.byType(AdaptiveDialog), findsNothing);
      }
    }, variant: variant);
    testWidgets(
      'grid choices return a value and stay on the owning navigator on $host',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 900 : 800, 600);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 400,
                  height: 400,
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => const Center(child: Text('anchor')),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final anchor = tester.element(find.text('anchor'));
        final choice = pickGrid<String>(
          context: anchor,
          title: 'grid',
          builder: (ctx) => Wrap(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'red'),
                child: const Text('red'),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(Navigator.of(anchor).canPop(), isTrue);
        expect(Navigator.of(anchor, rootNavigator: true).canPop(), isFalse);
        expect(
          find.byType(BottomSheet),
          desktop ? findsNothing : findsOneWidget,
        );
        await tester.tap(find.text('red'));
        await tester.pumpAndSettle();
        expect(await choice, 'red');
      },
      variant: variant,
    );

    testWidgets('non-dismissible $host ignores outside taps', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(desktop ? 900 : 800, 600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Text('home')),
        ),
      );
      final ctx = tester.element(find.text('home'));
      final result = showAdaptiveForm<bool>(
        context: ctx,
        size: FormSize.confirmation,
        barrierDismissible: false,
        builder: (ctx) => AdaptiveDialog(
          title: const Text('confirm'),
          content: const Text('prompt'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('cancel'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(host), findsOneWidget);
      expect(find.byIcon(Icons.close), findsNothing);
      if (desktop) {
        expect(tester.getSize(find.byType(AdaptiveDialog)).width, 360);
      }
      await tester.tap(find.text('cancel'));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    }, variant: variant);

    testWidgets('choice inside $host is local and preserves the form', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(desktop ? 900 : 800, 600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: Text('home')),
        ),
      );
      final ctx = tester.element(find.text('home'));
      var value = 1;
      final result = showAdaptiveForm<int>(
        context: ctx,
        builder: (ctx) => AdaptiveDialog(
          title: const Text('edit'),
          content: OptionField<int>(
            value: value,
            options: const [1, 2],
            title: 'choose',
            label: (n) => 'item $n',
            onChanged: (n) => value = n,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, value),
              child: const Text('done'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(OptionField<int>);
      await tester.tap(field);
      await tester.pumpAndSettle();
      if (desktop) {
        final items = tester.widgetList<PopupMenuItem<int>>(
          find.byType(PopupMenuItem<int>),
        );
        expect(items.first.enabled, isFalse);
        expect(items.where((item) => item.enabled).map((item) => item.value), [
          1,
          2,
        ]);
        expect(
          tester.getTopLeft(find.byType(PopupMenuItem<int>).first).dy,
          closeTo(tester.getBottomLeft(field).dy, 10),
        );
        expect(find.byType(BottomSheet), findsNothing);
      } else {
        expect(find.byType(BottomSheet), findsNWidgets(2));
      }
      await tester.tap(find.text('item 2'));
      await tester.pumpAndSettle();
      expect(find.byType(host), findsOneWidget);
      await tester.tap(find.text('done'));
      await tester.pumpAndSettle();
      expect(await result, 2);
    }, variant: variant);
  }
}
