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

/// Direct media streams rendered by the 1:1 call screen.
abstract interface class VideoCallStreams {
  rtc.MediaStream? get localVideoStream;
  rtc.MediaStream? get remoteVideoStream;
  bool get hasLocalVideo;
  bool get hasRemoteVideo;
}

abstract class WebRtcCall extends CallSession {
  WebRtcCall(super.account, super.room, super.peer, super.id, super.incoming);
  late final media = CallMedia(this);

  @override
  bool get canMute => live && media._microphone != null;

  @override
  bool get cameraEnabled => media.cameraEnabled;

  @override
  bool get cameraUnavailable => media.cameraUnavailable;

  @override
  bool get frontCamera => media.frontCamera;

  @override
  Future<void> mute(bool muted) async => media._mute(muted);

  @override
  Future<void> setCamera(bool enabled) => media.setCamera(enabled);

  @override
  Future<void> flipCamera() => media.flipCamera();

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
  rtc.MediaStream? _remote;
  bool cameraEnabled = false;
  bool cameraUnavailable = false;
  bool frontCamera = true;

  bool _hasVideo(rtc.MediaStream? stream) =>
      stream != null && stream.getVideoTracks().isNotEmpty;

  rtc.MediaStream? get localVideoStream =>
      _hasVideo(_microphone) ? _microphone : null;
  rtc.MediaStream? get remoteVideoStream => _hasVideo(_remote) ? _remote : null;
  bool get hasLocalVideo => _hasVideo(_microphone);
  bool get hasRemoteVideo => _hasVideo(_remote);

  void _mute(bool muted) {
    for (final track
        in _microphone?.getAudioTracks() ?? <rtc.MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
  }

  void _applyCamera() {
    for (final track
        in _microphone?.getVideoTracks() ?? <rtc.MediaStreamTrack>[]) {
      track.enabled = cameraEnabled;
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
    bool video = false,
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
              'video': video
                  ? {
                      'facingMode': frontCamera ? 'user' : 'environment',
                      'width': {'ideal': 1280},
                      'height': {'ideal': 720},
                    }
                  : false,
            });
    } catch (_) {
      throw CallEndReason.permission;
    }
    try {
      owner.check();
      if (video && !_hasVideo(stream)) {
        throw CallEndReason.permission;
      }
      if (mobileCalls) {
        await callChannel.invokeMethod<void>('start');
        _foreground = true;
        owner.check();
      }
      _microphone = stream;
      cameraEnabled = video;
      if (owner.microphoneMuted) _mute(true);
      _applyCamera();
      calls.refresh();
      return stream;
    } catch (_) {
      await Future.wait([_stopStream(stream), dispose()]);
      rethrow;
    }
  }

  Future<void> setCamera(bool enabled) async {
    _requireConsent();
    if (!_hasVideo(_microphone)) throw StateError('No local video track');
    cameraEnabled = enabled;
    cameraUnavailable = false;
    _applyCamera();
    calls.refresh();
  }

  Future<void> flipCamera() async {
    _requireConsent();
    final tracks = _microphone?.getVideoTracks() ?? <rtc.MediaStreamTrack>[];
    if (tracks.isEmpty) throw StateError('No local video track');
    if (kIsWeb) {
      final devices = await rtc.navigator.mediaDevices.enumerateDevices();
      final cameras = devices.where((d) => d.kind == 'videoinput').toList();
      if (cameras.length < 2) throw StateError('No second camera');
      final next = cameras.firstWhere(
        (d) => d.deviceId != (tracks.first.label),
        orElse: () => cameras.last,
      );
      final ok = await rtc.Helper.switchCamera(
        tracks.first,
        next.deviceId,
        _microphone,
      );
      if (!ok) throw StateError('Could not switch camera');
    } else {
      final ok = await rtc.Helper.switchCamera(tracks.first);
      if (ok == false) throw StateError('Could not switch camera');
    }
    frontCamera = !frontCamera;
    cameraUnavailable = false;
    calls.refresh();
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
    if (!owner.live) return;
    _remote = stream;
    calls.refresh();
    // Native WebRTC plays remote audio itself. The web renderer is kept for
    // audio playback and only used directly when no video view hosts it.
    if (!kIsWeb) return;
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
    _remote = null;
    _foreground = false;
    cameraEnabled = false;
    await Future.wait<void>([
      if (stream != null) _stopStream(stream, external: published),
      if (foreground) callChannel.invokeMethod<void>('stop'),
      if (output != null) output.dispose(),
    ]);
  }
}
