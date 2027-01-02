// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/timeline/room_activity_tile.dart';

void main() {
  for (final (platform, width, dark) in [
    (TargetPlatform.android, 320.0, true),
    (TargetPlatform.linux, 1000.0, false),
  ]) {
    testWidgets(
      'presence labels and times share an opaque pill at 130% on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 680);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final theme = dark ? AppThemeTokens.dark() : AppThemeTokens.light();
        final at = DateTime(2026, 1, 1, 14, 32);
        const longName = '这是一个很长的成员昵称，用来验证换行后文字和时间仍然清晰';
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              backgroundColor: dark ? Colors.white : Colors.black,
              body: Column(
                children: [
                  RoomActivityTile(
                    RoomActivity(RoomActivityKind.online, at, name: '小林'),
                  ),
                  RoomActivityTile(
                    RoomActivity(RoomActivityKind.offline, at, name: longName),
                  ),
                ],
              ),
            ),
          ),
        );
        final tiles = find.byType(RoomActivityTile);
        final context = tester.element(tiles.first);
        final time = TimeOfDay.fromDateTime(at).format(context);
        final colors = BubbleColors.message(
          theme.colorScheme,
          mine: false,
          mentionsMe: false,
        );
        for (final (tile, text) in [
          (tiles.first, context.l10n.roomEventOnline('小林')),
          (tiles.last, context.l10n.roomEventOffline(longName)),
        ]) {
          final pill = find.descendant(
            of: tile,
            matching: find.byType(Material),
          );
          final surface = tester.widget<Material>(pill);
          expect(surface.color, colors.background);
          expect(surface.color!.a, 1);
          final rect = tester.getRect(pill);
          expect(rect.center.dx, closeTo(width / 2, .1));
          final label = find.descendant(of: pill, matching: find.text(text));
          final stamp = find.descendant(of: pill, matching: find.text(time));
          expect(tester.widget<Text>(label).style!.color, colors.bubbleBody);
          expect(tester.widget<Text>(stamp).style!.color, colors.bubbleStamp);
          for (final child in [label, stamp]) {
            final bounds = tester.getRect(child);
            expect(rect.deflate(3).intersect(bounds), bounds);
          }
          if (text.contains(longName)) {
            if (width == 320) {
              expect(
                tester.getTopLeft(stamp).dy,
                greaterThanOrEqualTo(tester.getBottomLeft(label).dy),
              );
            }
          } else {
            expect(rect.width, lessThan(width - 40));
            final radius = surface.borderRadius!
                .resolve(TextDirection.ltr)
                .topLeft
                .x;
            expect(radius, greaterThanOrEqualTo(rect.height / 2));
          }
        }
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'availability, membership and role changes have distinct labels',
    (tester) async {
      const labels = {
        RoomActivityKind.online: 'came online',
        RoomActivityKind.offline: 'went offline',
        RoomActivityKind.joined: 'joined',
        RoomActivityKind.left: 'left',
        RoomActivityKind.member: 'became a regular member',
      };
      await tester.pumpWidget(
        MaterialApp(
          theme: AppThemeTokens.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: Column(
              children: [
                for (final kind in labels.keys)
                  RoomActivityTile(
                    RoomActivity(kind, DateTime(2026), name: 'Alex'),
                  ),
              ],
            ),
          ),
        ),
      );
      for (final label in labels.values) {
        expect(find.text('Alex $label'), findsOneWidget);
      }
    },
  );

  testWidgets('group events use a separate small timestamp', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeTokens.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: RoomActivityTile(
            RoomActivity(
              RoomActivityKind.joined,
              DateTime(2026, 1, 1, 14, 32),
              name: 'Alex',
            ),
          ),
        ),
      ),
    );
    final label = find.text('Alex joined');
    final stamp = find.text(
      const TimeOfDay(hour: 14, minute: 32).format(tester.element(label)),
    );
    expect(
      tester.getTopLeft(stamp).dx - tester.getTopRight(label).dx,
      closeTo(6, .1),
    );
    expect(
      tester.widget<Text>(stamp).style!.fontSize,
      lessThan(tester.widget<Text>(label).style!.fontSize!),
    );
    expect(find.textContaining('·'), findsNothing);
  });
}
