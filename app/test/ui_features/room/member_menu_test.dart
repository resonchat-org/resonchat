// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/ui_core/overlays/anchored_panel.dart';
import 'package:resonchat/ui_features/room/member_list.dart';
import 'package:resonchat/ui_features/room/xmpp/member_actions.dart';

void main() {
  testWidgets('member hover card stays outside the right sidebar', (
    tester,
  ) async {
    const row = ValueKey('row');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: SizedBox(
              width: 240,
              child: MemberRow(
                key: row,
                name: 'Pat',
                address: 'pat@example.org',
                onSelected: () {},
                avatarBuilder: (radius) => SizedBox.square(
                  dimension: radius * 2,
                  key: ValueKey(radius),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    tester.state<TooltipState>(find.byType(Tooltip)).ensureTooltipVisible();
    await tester.pumpAndSettle();
    final card = tester.getRect(find.byKey(const ValueKey<double>(24)));
    expect(card.right, lessThan(tester.getTopLeft(find.byKey(row)).dx));
    expect(card.bottom, lessThanOrEqualTo(600));
    Tooltip.dismissAllToolTips();
    await tester.pumpAndSettle();
  });

  for (final desktop in [false, true]) {
    testWidgets(
      'member menu anchors to a row and respects live moderation permissions',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(
          desktop ? 980 : 360,
          desktop ? 640 : 350,
        );
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        var role = 'moderator';
        var affiliation = 'admin';
        OccupantAction? result;
        const row = ValueKey('member');
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: desktop ? 250 : 360,
                  child: MemberList<String>(
                    groups: const {
                      'Participants': ['Pat'],
                    },
                    matches: (name, query) => true,
                    tile: (anchor, name) => ListTile(
                      key: row,
                      title: Text(name),
                      onTap: () async {
                        result = await showOccupantMenu(
                          context: anchor,
                          live: Occupant(
                            nick: name,
                            affiliation: 'member',
                            role: 'participant',
                            realJid: 'pat@example.org',
                          ),
                          caps: RoomSelfCapabilities(
                            affiliation: affiliation,
                            role: role,
                            joined: true,
                            privateNonAnonymous: true,
                            allowPm: true,
                            canInvite: true,
                            canChangeSubject: true,
                          ),
                          onRoster: true,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final l = tester.element(find.byKey(row)).l10n;
        Future<void> open() async {
          await tester.tap(find.byKey(row));
          await tester.pumpAndSettle();
          final bubble = tester.widget<MenuBubble>(find.byType(MenuBubble));
          expect(bubble.edge, desktop ? AxisDirection.right : isNotNull);
          expect(find.byType(Dialog), findsNothing);
          expect(find.byType(BottomSheet), findsNothing);
          expect(find.text(l.privateChat), findsOneWidget);
        }

        await open();
        expect(
          tester.getSize(find.widgetWithText(ListTile, l.privateChat)).width,
          216,
        );
        expect(find.text(l.roomModeration), findsOneWidget);
        expect(find.text(l.roomAdministration), findsOneWidget);
        expect(find.text(l.revokeSpeakingPermission), findsOneWidget);
        expect(find.text(l.banFromRoom), findsOneWidget);
        if (desktop) {
          expect(
            tester.getTopRight(find.text(l.privateChat)).dx,
            lessThan(tester.getTopLeft(find.byKey(row)).dx),
          );
        }
        await tester.ensureVisible(find.text(l.revokeSpeakingPermission));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.revokeSpeakingPermission));
        await tester.pumpAndSettle();
        expect(result, OccupantAction.revokeVoice);
        role = 'participant';
        await open();
        expect(find.text(l.roomModeration), findsNothing);
        expect(find.text(l.revokeSpeakingPermission), findsNothing);
        expect(find.text(l.banFromRoom), findsOneWidget);
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
        affiliation = 'member';
        await open();
        expect(find.text(l.roomModeration), findsNothing);
        expect(find.text(l.banFromRoom), findsNothing);
      },
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.linux : TargetPlatform.android,
      ),
    );
  }
}
