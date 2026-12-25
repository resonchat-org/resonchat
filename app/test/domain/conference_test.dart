// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/webrtc/conference.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';
import 'package:resonchat/protocols/matrix/rtc/participants.dart';
import 'package:resonchat/ui_features/calls/conference_grid.dart';

void main() {
  test('relay discovery accepts IPv6, TCP and TLS but not arbitrary URLs', () {
    for (final url in [
      'turn:[::1]:3478?transport=udp',
      'turns:turn.example:443?transport=tcp',
    ]) {
      expect(
        hasTurnServer([
          {
            'urls': ['stun:example.org', url],
          },
        ]),
        true,
      );
      expect(
        hasTurnServer([
          {'urls': url},
        ]),
        true,
      );
    }
    expect(
      hasTurnServer([
        null,
        {},
        {
          'urls': ['stun:host', 'https://turn:example', 'turn:'],
        },
      ]),
      false,
    );
  });

  test('conference recipients use full Matrix identities and exclude blocked and departed devices', () {
    MatrixRtcCallMember member(String user, String id) =>
        MatrixRtcCallMember.fromJson({
          'device_id': id,
          'application': 'm.call',
          'scope': 'm.room',
          'm.call.intent': 'video',
        }, senderId: user);
    const alice = '@a:example.org:8448';
    const bob = '@b:example.org';
    final members = [
      member(alice, 'A'),
      member(alice, 'B'),
      member(bob, 'A'),
      member('@ignored:example.org', 'C'),
    ];
    Map<String, MatrixRtcCallMember> resolve(String? directPeer) =>
        callRecipients(
          members,
          own: '$alice:A',
          directPeer: directPeer,
          allowed: (user) => user == alice || user == bob,
        );
    expect(resolve(null).keys, unorderedEquals(['$alice:B', '$bob:A']));
    expect(resolve(bob).keys, ['$bob:A']);
    expect(resolve(bob).values.single.toJson()['m.call.intent'], 'video');
    members.removeWhere((m) => m.senderId == bob);
    expect(resolve(null).keys, ['$alice:B']);
    expect(resolve(bob), isEmpty);
  });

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
