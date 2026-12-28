// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Contact rows share one height: one-line shortcuts and two-line rows
// (title plus a single second line) both use the chat-list row height.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/contacts/contacts_tiles.dart';
import 'package:resonchat/ui_features/dialog_cell.dart';

Widget wrap(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: AppThemeTokens.light(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('zh'),
  home: Scaffold(body: child),
);

void main() {
  for (final scale in [0.85, 1.15, 1.3]) {
    testWidgets('contact rows stay aligned at $scale', (tester) async {
      await tester.pumpWidget(
        wrap(
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Column(
              children: [
                ContactActionTile(
                  icon: Icons.person_add_outlined,
                  title: 'Add contact',
                  onTap: () {},
                ),
                const GroupsBookmarkEntry(count: 2),
              ],
            ),
          ),
        ),
      );
      expect(find.text('2'), findsOneWidget);
      expect(
        tester.getCenter(find.text('2')).dx,
        greaterThan(tester.getCenter(find.byType(DialogCell).last).dx),
      );
      final rows = find.byType(DialogCell);
      final height = tester.getSize(rows.first).height;
      expect(tester.getSize(rows.last).height, height);
      expect(
        height,
        scale < 1
            ? lessThan(AppDimens.chatsRowHeight)
            : greaterThan(AppDimens.chatsRowHeight),
      );
    });
  }

  testWidgets('group counts stay visible with large text', (tester) async {
    await tester.pumpWidget(
      wrap(
        const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2.5)),
          child: Column(children: [GroupsBookmarkEntry(count: 2)]),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(DialogCell)).height,
      greaterThan(AppDimens.chatsRowHeight),
    );
  });

  testWidgets('one-line and two-line contact rows are the same height', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        Column(
          children: [
            ContactActionTile(
              icon: Icons.person_add_outlined,
              title: 'Add contact',
              onTap: () {},
            ),
            AddJidTile(jid: 'alice@example.com', onTap: () {}),
            AddGroupTile(jid: 'room@conference.example.com', onTap: () {}),
            const GroupsBookmarkEntry(count: 2),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final heights = tester
        .renderObjectList<RenderBox>(find.byType(DialogCell))
        .map((box) => box.size.height)
        .toList();
    expect(heights, hasLength(4));
    expect(heights.toSet(), {AppDimens.chatsRowHeight});
  });

  testWidgets('list rows are flat full-width items, not rounded cards', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        SizedBox(
          width: 300,
          child: DialogCell(
            leading: const SizedBox(width: 44, height: 44),
            title: 'Bob',
            onTap: () {},
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(DialogCell)).width, 300);
    final cell = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byType(DialogCell),
        matching: find.byType(AnimatedContainer),
      ),
    );
    final decoration = cell.decoration as BoxDecoration?;
    expect(decoration?.borderRadius, isNull);
  });

  testWidgets('contact selection highlight uses an inset rounded box', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        Column(
          children: [
            SizedBox(
              width: 300,
              child: DialogCell(
                leading: const SizedBox(width: 44, height: 44),
                title: 'Bob',
                selected: true,
                roundedSelection: true,
                onTap: () {},
              ),
            ),
          ],
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(DialogCell)),
      const Size(300, AppDimens.chatsRowHeight),
    );
    final decorations = tester
        .widgetList<AnimatedContainer>(
          find.descendant(
            of: find.byType(DialogCell),
            matching: find.byType(AnimatedContainer),
          ),
        )
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .where((decoration) => decoration.borderRadius != null)
        .toList();
    expect(decorations, hasLength(1));
    expect(
      decorations.single.borderRadius,
      BorderRadius.circular(AppDimens.menuRadius),
    );
    expect(decorations.single.color, isNotNull);
  });
}
