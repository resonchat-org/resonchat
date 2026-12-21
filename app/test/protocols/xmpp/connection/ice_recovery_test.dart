// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/protocols/xmpp/connection/ice_recovery.dart';

import '../../../domain/call_fixture.dart';

void main() {
  tearDown(() => calls.configure(false, false));
  testWidgets(
    'ICE ignores brief drops and waits for signalling before retrying',
    (tester) async {
      calls.configure(true, false);
      final call = TestCall('a');
      calls.claim(call);
      var attempts = 0;
      var online = false;
      final recovery = IceRecovery(
        call,
        online: () => online,
        restart: (_) async {
          attempts++;
        },
      );
      recovery.disconnected();
      expect(call.state, CallState.incoming);
      recovery.connected();
      final start = call.connectedAt;
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 2));
      recovery.connected();
      await tester.pump(const Duration(seconds: 12));
      expect(attempts, 0);
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 15));
      expect(attempts, 0);
      online = true;
      await tester.pump(const Duration(seconds: 2));
      expect(attempts, 1);
      recovery.negotiated();
      await tester.pump(const Duration(seconds: 18));
      expect(attempts, 2);
      recovery.connected();
      await tester.pump(const Duration(seconds: 60));
      expect(call.state, CallState.connected);
      expect(call.connectedAt, start);
      await call.hangUp();
    },
  );

  testWidgets(
    'hung ICE restarts and duplicate events do not extend the deadline',
    (tester) async {
      calls.configure(true, true);
      final call = TestCall('a');
      calls.claim(call);
      final pending = Completer<void>();
      var restarts = 0;
      final recovery = IceRecovery(
        call,
        online: () => true,
        restart: (current) async {
          restarts++;
          await pending.future;
          expect(current(), false);
        },
      );
      recovery.connected();
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 10));
      expect(restarts, 1);
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 50));
      expect(call.reason, CallEndReason.relayFailed);
      pending.complete();
      await tester.pump();
      recovery.connected();
      expect(call.state, CallState.ended);
      expect(call.releases, 1);
    },
  );

  testWidgets(
    'a previous network cannot finish a restart after recovery or disable',
    (tester) async {
      calls.configure(true, false);
      final call = TestCall('a');
      calls.claim(call);
      final pending = Completer<void>();
      var sends = 0;
      final recovery = IceRecovery(
        call,
        online: () => true,
        restart: (current) async {
          await pending.future;
          if (!current()) throw StateError('stale offer');
          sends++;
        },
      );
      recovery.connected();
      recovery.disconnected();
      await tester.pump(const Duration(seconds: 9));
      recovery.connected();
      recovery.disconnected();
      pending.complete();
      await tester.pump();
      expect(sends, 0);
      expect(call.state, CallState.reconnecting);
      calls.configure(false, false);
      await tester.pump(const Duration(seconds: 60));
      expect(sends, 0);
      expect(call.releases, 1);
    },
  );
}
