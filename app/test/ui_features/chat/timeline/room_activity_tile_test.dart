// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/timeline/room_activity_tile.dart';

void main() {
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
