// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';
import 'package:resonchat/protocols/matrix/rtc/participants.dart';

void main() {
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
}
