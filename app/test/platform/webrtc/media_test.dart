// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/platform/webrtc/media.dart';

import '../../domain/calls/call_fixture.dart';

class _MediaCall extends WebRtcCall {
  _MediaCall() : super(TestCall('a').account, 'room', 'peer', 'id', false);
  @override
  Future<void> answer() async {}
  @override
  Future<void> release(bool signal) => media.dispose();
}

class _Track extends Fake implements rtc.MediaStreamTrack {
  @override
  bool enabled = true;
  int stops = 0;
  @override
  Future<void> stop() async {
    stops++;
  }
}

class _Stream extends Fake implements rtc.MediaStream {
  final track = _Track();
  int disposals = 0;
  @override
  List<rtc.MediaStreamTrack> getTracks() => [track];
  @override
  List<rtc.MediaStreamTrack> getAudioTracks() => [track];
  @override
  List<rtc.MediaStreamTrack> getVideoTracks() => const [];
  @override
  Future<void> dispose() async {
    disposals++;
  }
}

class _VideoTrack extends Fake implements rtc.MediaStreamTrack {
  @override
  bool enabled = true;
  int stops = 0;
  @override
  Future<void> stop() async {
    stops++;
  }
}

class _VideoStream extends Fake implements rtc.MediaStream {
  final audio = _Track();
  final video = _VideoTrack();
  int disposals = 0;
  @override
  List<rtc.MediaStreamTrack> getTracks() => [audio, video];
  @override
  List<rtc.MediaStreamTrack> getAudioTracks() => [audio];
  @override
  List<rtc.MediaStreamTrack> getVideoTracks() => [video];
  @override
  Future<void> dispose() async {
    disposals++;
  }
}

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

  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => calls.configure(false, false));
  test('microphone controls follow capture while still ringing', () async {
    calls.configure(true, false);
    final operations = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(callChannel, (method) async {
      operations.add(method.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(callChannel, null));
    final call = _MediaCall();
    calls.claim(call);
    final stream = _Stream();
    expect(call.canMute, false);
    await call.interrupt(true);
    await call.media.microphone(capture: () async => stream);
    expect(stream.track.enabled, false);
    call.update(CallState.ringing);
    expect(call.canMute, true);
    await call.interrupt(false);
    expect(stream.track.enabled, true);
    await call.setMuted(true);
    expect(stream.track.enabled, false);
    await call.hangUp();
    await call.media.dispose();
    expect(operations, mobileCalls ? ['start', 'stop'] : isEmpty);
    expect(call.canMute, false);
    expect(stream.track.stops, 1);
    expect(stream.disposals, 1);
  });

  test('a microphone returned after disable is immediately closed', () async {
    calls.configure(true, false);
    final call = _MediaCall();
    calls.claim(call);
    final stream = _Stream();
    final capture = Completer<rtc.MediaStream>();
    final requested = Completer<void>();
    final result = call.media.microphone(
      capture: () {
        requested.complete();
        return capture.future;
      },
    );
    await requested.future;
    calls.configure(false, false);
    capture.complete(stream);
    await expectLater(result, throwsStateError);
    expect(stream.track.stops, 1);
    expect(stream.disposals, 1);
  });

  test(
    'video capture exposes local and remote streams and camera mute',
    () async {
      calls.configure(true, false);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(callChannel, (method) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(callChannel, null));
      final call = _MediaCall();
      calls.claim(call);
      call.update(CallState.connecting);
      final stream = _VideoStream();
      await call.media.microphone(capture: () async => stream, video: true);
      expect(call.cameraEnabled, isTrue);
      expect(stream.video.enabled, isTrue);
      expect(call.media.localVideoStream, same(stream));
      await call.setCamera(false);
      expect(call.cameraEnabled, isFalse);
      expect(stream.video.enabled, isFalse);
      await call.setCamera(true);
      expect(stream.video.enabled, isTrue);
      await call.media.play(stream);
      expect(call.media.remoteVideoStream, same(stream));
      await call.hangUp();
      expect(stream.audio.stops, 1);
      expect(stream.video.stops, 1);
      expect(stream.disposals, 1);
      expect(call.media.localVideoStream, isNull);
      expect(call.media.remoteVideoStream, isNull);
    },
  );

  test('disabled calls cannot reach media plugins', () async {
    final call = TestCall('a');
    expect(calls.claim(call), false);
    final media = CallMedia(call);
    await expectLater(media.connect({}), throwsStateError);
    await expectLater(media.microphone(), throwsStateError);
  });

  test('relay-only never falls back to STUN', () async {
    calls.configure(true, true);
    final call = TestCall('a');
    calls.claim(call);
    call.update(CallState.connecting);
    await expectLater(
      CallMedia(call).connect({
        'iceServers': [
          {
            'urls': ['stun:example.org'],
          },
        ],
      }),
      throwsA(CallEndReason.noRelay),
    );
    await call.reject();
  });

  test(
    'ringing never prompts for a microphone or creates an ICE connection',
    () async {
      calls.configure(true, false);
      final call = TestCall('a');
      expect(calls.claim(call), true);
      final media = CallMedia(call);
      await expectLater(media.microphone(), throwsStateError);
      await expectLater(media.connect({}), throwsStateError);
      await call.reject();
    },
  );
}
