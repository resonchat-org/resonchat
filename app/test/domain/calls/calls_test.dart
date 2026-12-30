// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/calls/calls.dart';

import 'call_fixture.dart';

class _SlowAudioCall extends TestCall {
  _SlowAudioCall() : super('a');
  final startedMute = Completer<void>();
  final finishMute = Completer<void>();
  final changes = <bool>[];

  @override
  Future<void> mute(bool value) async {
    changes.add(value);
    if (!startedMute.isCompleted) {
      startedMute.complete();
      await finishMute.future;
    }
    await super.mute(value);
  }
}

void main() {
  tearDown(() => calls.configure(false, false));

  test('concurrent hangups wait for a single release', () async {
    calls.configure(true, false);
    final call = TestCall('a')..releasing = Completer();
    calls.claim(call);
    final first = call.reject();
    var done = false;
    final second = call.hangUp().then((_) => done = true);
    await Future<void>.delayed(Duration.zero);
    expect(done, false);
    expect(call.endedAt, isNotNull);
    expect(call.reason, CallEndReason.rejected);
    call.releasing!.complete();
    await first;
    await second;
    expect(call.releases, 1);
    expect(calls.current, isNull);
  });

  test('audio focus recovery cannot unmute a pending manual mute', () async {
    calls.configure(true, false);
    final call = _SlowAudioCall();
    calls.claim(call);
    call.update(CallState.connected);
    final mute = call.setMuted(true);
    await call.startedMute.future;
    final pause = call.interrupt(true);
    final resume = call.interrupt(false);
    expect(call.muted, true);
    expect(call.changes, [true]);
    call.finishMute.complete();
    await Future.wait([mute, pause, resume]);
    expect(call.hardwareMuted, true);
    expect(call.changes, everyElement(true));
    await call.hangUp();
  });

  test('hanging up drops a queued audio resume', () async {
    calls.configure(true, false);
    final call = _SlowAudioCall();
    calls.claim(call);
    call.update(CallState.connected);
    final pause = call.interrupt(true);
    await call.startedMute.future;
    final resume = call.interrupt(false);
    await call.hangUp();
    call.finishMute.complete();
    await Future.wait([pause, resume]);
    expect(call.changes, [true]);
  });

  test(
    'focus changes respect manual mute and never reopen a stopped mic',
    () async {
      calls.configure(true, false);
      final call = TestCall('a');
      calls.claim(call);
      call.update(CallState.connected);
      await call.interrupt(true);
      expect(call.hardwareMuted, true);
      await call.setMuted(true);
      await call.interrupt(false);
      expect(call.hardwareMuted, true);
      await call.hangUp();
      await call.interrupt(false);
      expect(call.hardwareMuted, true);
    },
  );

  test(
    'disable during answer invalidates old callbacks across re-enable',
    () async {
      calls.configure(true, false);
      final call = TestCall('a');
      expect(calls.claim(call), true);
      expect(calls.claim(TestCall('b')), false);
      final answering = call.accept();
      calls.configure(false, false);
      calls.configure(true, false);
      call.pending.complete();
      await answering;
      expect(call.state, CallState.ended);
      expect(call.releases, 1);
      expect(calls.current, isNull);
    },
  );

  test('a recording reserves the microphone across accounts', () async {
    calls.configure(true, false);
    calls.recording = true;
    expect(calls.claim(TestCall('a')), false);
    calls.recording = false;
    final call = TestCall('b');
    expect(calls.claim(call), true);
    call.pending.complete();
    await call.accept();
    await call.setMuted(true);
    expect(call.muted, isTrue);
    expect(call.connectedAt, isNotNull);
    await call.hangUp();
    expect(calls.current, isNull);
  });
}
