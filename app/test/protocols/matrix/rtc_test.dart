// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/matrix/calls.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';

import 'session_fixture.dart';

void main() {
  test('RTC maintenance retries only temporary signalling failures', () {
    expect(transientRtcError(TimeoutException('sync')), true);
    expect(transientRtcError(http.ClientException('offline')), true);
    for (final status in [408, 429, 502, 503]) {
      expect(
        transientRtcError(mx.MatrixException(http.Response('{}', status))),
        true,
      );
    }
    for (final status in [400, 401, 403, 404]) {
      expect(
        transientRtcError(mx.MatrixException(http.Response('{}', status))),
        false,
      );
    }
    expect(transientRtcError(CallEndReason.identity), false);
  });

  test('MatrixRTC membership expires, tolerates malformed peers and clears on leave', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final session = createMatrixSession(
      const StoredAccount(id: 'm', config: MatrixConfig('@alice:example.org')),
      db,
      ConversationVisibility(),
    );
    addTearDown(session.dispose);
    final room = session.client.rooms.single;
    mx.Event event(
      String device,
      Map<String, dynamic> content, {
      String? type,
    }) => mx.Event(
      content: content,
      type: type ?? MatrixRtcCallMember.eventType,
      stateKey: device,
      eventId: mx.EventId('\$$device'),
      senderId: const mx.UserId('@bob:example.org'),
      originServerTs: DateTime.now(),
      room: room,
    );
    // Populate the fixture just as a sync would, without opening a connection.
    // ignore: invalid_use_of_internal_member
    void applyState(mx.Event event) => room.setState(event);
    void add(String device, int expires) => applyState(
      event(device, {
        'application': 'm.call',
        'device_id': device,
        'expires': expires,
        'focus_active': {'type': 'livekit'},
        'm.call.intent': 'voice',
      }),
    );
    add('old', -1000);
    add('live', 60000);
    applyState(event('bad', {'device_id': false, 'foci_preferred': 1}));
    expect(room.getActiveMatrixRtcMembers().single.deviceId, 'live');
    applyState(event('live', {}));
    expect(room.getActiveMatrixRtcMembers(), isEmpty);
    expect(calls.enabled, isFalse);
    session.client.onTimelineEvent.add(
      event('legacy', {}, type: 'm.call.invite'),
    );
    session.client.onTimelineEvent.add(
      event('rtc', {
        'notification_type': 'ring',
        'lifetime': 30000,
        'm.mentions': {'room': true},
      }, type: mx.RtcNotificationContent.eventType),
    );
    await Future<void>.delayed(Duration.zero);
    expect(calls.current, isNull);
    expect(session.calls.canCall(room.id), false);
    await expectLater(session.calls.startCall(room.id), throwsStateError);
  });
}
