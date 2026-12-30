// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/webrtc/conference.dart';
import 'package:resonchat/ui_features/calls/conference_grid.dart';

void main() {
  testWidgets(
    'group layout shows every participant on a narrow device without clipping controls',
    (tester) async {
      List<CallParticipant> participants(int count) => List.generate(
        count,
        (i) => (
          identity: '$i',
          name: '@member$i:example.org',
          local: i == 0,
          speaking: i == 1,
          muted: i == 2,
          video: null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 480,
              child: ConferenceGrid(participants(4)),
            ),
          ),
        ),
      );
      expect(find.text('You'), findsOneWidget);
      expect(find.text('@member3:example.org'), findsOneWidget);
      expect(find.byIcon(Icons.mic_off), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
