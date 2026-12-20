// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'package:resonchat/domain/calls/calls.dart';

const callChannel = MethodChannel('org.resonchat.resonchat/calls');
bool get androidCalls =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool get mobileCalls =>
    androidCalls || (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

bool hasTurnServer(Iterable<dynamic> servers) {
  for (final server in servers.whereType<Map>()) {
    final urls = server['urls'];
    for (final url in (urls is List ? urls : [urls]).whereType<String>()) {
      if (RegExp(
        r'^turns?:[^\s/?]+(?:\?transport=(?:tcp|udp))?$',
        caseSensitive: false,
      ).hasMatch(url)) {
        return true;
      }
    }
  }
  return false;
}

abstract class WebRtcCall extends CallSession {
  WebRtcCall(super.account, super.room, super.peer, super.id, super.incoming);
  late final media = CallMedia(this);

  @override
  bool get canMute => live && media._microphone != null;

  @override
  Future<void> mute(bool muted) async => media._mute(muted);

  @override
  Future<void> selectAudioDevice(String id, {required bool input}) =>
      media.selectAudioDevice(id, input: input);
}

/// Each asynchronous media operation belongs to one call, even when accounts
/// or the privacy switch change while a permission dialog is open.
class CallMedia {
  CallMedia(this.owner);
  final CallSession owner;
  rtc.RTCVideoRenderer? _output;
  rtc.MediaStream? _microphone;

  void _mute(bool muted) {
    for (final track
        in _microphone?.getAudioTracks() ?? <rtc.MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
  }

  bool _foreground = false;

  void _requireConsent() {
    owner.check();
    if (owner.state == CallState.incoming) {
      throw StateError('Waiting for the user to accept');
    }
  }

  Future<rtc.RTCPeerConnection> connect(Map<String, dynamic> config) async {
    _requireConsent();
    if (calls.relay) {
      final servers = config['iceServers'] as List?;
      if (servers == null || !hasTurnServer(servers)) {
        throw CallEndReason.noRelay;
      }
      config = {...config, 'iceTransportPolicy': 'relay'};
    }
    final pc = await rtc.createPeerConnection(config);
    if (!owner.live) {
      await pc.close();
      await pc.dispose();
      owner.check();
    }
    return pc;
  }

  Future<rtc.MediaStream> microphone({
    Future<rtc.MediaStream> Function()? capture,
  }) async {
    _requireConsent();
    final rtc.MediaStream stream;
    if (androidCalls) {
      await rtc.Helper.setAndroidAudioConfiguration(
        rtc.AndroidAudioConfiguration(
          manageAudioFocus: false,
          androidAudioMode: rtc.AndroidAudioMode.inCommunication,
          androidAudioStreamType: rtc.AndroidAudioStreamType.voiceCall,
          androidAudioAttributesUsageType:
              rtc.AndroidAudioAttributesUsageType.voiceCommunication,
          androidAudioAttributesContentType:
              rtc.AndroidAudioAttributesContentType.speech,
        ),
      );
      owner.check();
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await rtc.Helper.setAppleAudioIOMode(rtc.AppleAudioIOMode.localAndRemote);
      owner.check();
    }
    try {
      stream = capture != null
          ? await capture()
          : await rtc.navigator.mediaDevices.getUserMedia({
              'audio': true,
              'video': false,
            });
    } catch (_) {
      throw CallEndReason.permission;
    }
    try {
      owner.check();
      if (mobileCalls) {
        await callChannel.invokeMethod<void>('start');
        _foreground = true;
        owner.check();
      }
      _microphone = stream;
      if (owner.microphoneMuted) _mute(true);
      calls.refresh();
      return stream;
    } catch (_) {
      await Future.wait([_stopStream(stream), dispose()]);
      rethrow;
    }
  }

  static Future<void> _stopStream(
    rtc.MediaStream stream, {
    bool external = false,
  }) async {
    try {
      await Future.wait(stream.getTracks().map((track) => track.stop()));
    } finally {
      if (!external) await stream.dispose();
    }
  }

  Future<void> play(rtc.MediaStream stream) async {
    if (!kIsWeb || !owner.live) return;
    final output = rtc.RTCVideoRenderer();
    await output.initialize();
    if (!owner.live) {
      await output.dispose();
      return;
    }
    final previous = _output;
    _output = output;
    output.srcObject = stream;
    await previous?.dispose();
  }

  Future<void> selectAudioDevice(String id, {required bool input}) async {
    _requireConsent();
    if (input) {
      await rtc.Helper.selectAudioInput(id);
    } else if (kIsWeb) {
      if (await _output?.audioOutput(id) != true) {
        throw UnsupportedError('Audio output selection unavailable');
      }
    } else {
      await rtc.Helper.selectAudioOutput(id);
    }
  }

  /// LiveKit disposes published streams when the room disconnects.
  Future<void> dispose({bool published = false}) async {
    final stream = _microphone;
    final output = _output;
    final foreground = _foreground;
    _microphone = null;
    _output = null;
    _foreground = false;
    await Future.wait<void>([
      if (stream != null) _stopStream(stream, external: published),
      if (foreground) callChannel.invokeMethod<void>('stop'),
      if (output != null) output.dispose(),
    ]);
  }
}
