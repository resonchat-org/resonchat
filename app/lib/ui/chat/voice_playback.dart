// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared voice / audio message playback (monocles background playback +
// mini player). One player is shared by every chat bubble, so starting a
// clip pauses whatever was playing before.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/calls/calls.dart';

/// Audio bytes or URL handed to the playback backend.
class VoiceSource {
  const VoiceSource.bytes(Uint8List this.bytes, {this.mime = ''}) : url = '';
  const VoiceSource.url(this.url, {this.mime = ''}) : bytes = null;

  final Uint8List? bytes;
  final String url;
  final String mime;
}

/// Playback speeds offered by the in-bubble "1x" chip (Telegram cycles
/// 1x → 1.5x → 2x).
const List<double> kVoiceSpeeds = <double>[1.0, 1.5, 2.0];

/// Small interface over audioplayers so the controller is unit-testable
/// without a platform audio plugin.
abstract class VoiceAudioBackend {
  Stream<Duration> get onPosition;
  Stream<Duration> get onDuration;
  Stream<void> get onComplete;

  Future<void> play(VoiceSource source, {required double speed});
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration position);
  Future<void> setSpeed(double speed);
  Future<void> stop();
  Future<void> dispose();
}

class AudioplayersVoiceBackend implements VoiceAudioBackend {
  AudioplayersVoiceBackend([AudioPlayer? player])
    : _player = player ?? AudioPlayer();

  final AudioPlayer _player;

  @override
  Stream<Duration> get onPosition => _player.onPositionChanged;

  @override
  Stream<Duration> get onDuration => _player.onDurationChanged;

  @override
  Stream<void> get onComplete => _player.onPlayerComplete;

  @override
  Future<void> play(VoiceSource source, {required double speed}) async {
    await _player.stop();
    await _player.setReleaseMode(ReleaseMode.stop);
    final Source src;
    final bytes = source.bytes;
    if (bytes != null) {
      src = BytesSource(
        bytes,
        mimeType: source.mime.isEmpty ? null : source.mime,
      );
    } else {
      src = UrlSource(
        source.url,
        mimeType: source.mime.isEmpty ? null : source.mime,
      );
    }
    await _player.play(src);
    if (speed != 1.0) {
      try {
        await _player.setPlaybackRate(speed);
      } catch (_) {
        // Some platform decoders reject rate changes; keep playing at 1x.
      }
    }
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setSpeed(double speed) => _player.setPlaybackRate(speed);

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> dispose() => _player.dispose();
}

@immutable
class VoicePlaybackState {
  const VoicePlaybackState({
    this.activeId,
    this.chatKey = '',
    this.title = 'Voice message',
    this.playing = false,
    this.loading = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.speed = 1.0,
    this.error,
  });

  /// Message id currently loaded in the shared player; null when idle.
  final String? activeId;
  final String chatKey;
  final String title;
  final bool playing;
  final bool loading;
  final Duration position;
  final Duration duration;
  final double speed;
  final String? error;

  bool get active => activeId != null;

  double get progress {
    final ms = duration.inMilliseconds;
    if (ms <= 0) return 0;
    return (position.inMilliseconds / ms).clamp(0.0, 1.0);
  }

  VoicePlaybackState copyWith({
    String? activeId,
    bool clearActive = false,
    String? chatKey,
    String? title,
    bool? playing,
    bool? loading,
    Duration? position,
    Duration? duration,
    double? speed,
    String? error,
    bool clearError = false,
  }) {
    return VoicePlaybackState(
      activeId: clearActive ? null : (activeId ?? this.activeId),
      chatKey: chatKey ?? this.chatKey,
      title: title ?? this.title,
      playing: playing ?? this.playing,
      loading: loading ?? this.loading,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      speed: speed ?? this.speed,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Owns the single shared [AudioPlayer] and exposes its state to bubbles and
/// the mini player. Survives chat navigation, so playback continues while the
/// user browses another conversation.
class VoicePlaybackController extends ChangeNotifier {
  VoicePlaybackController({VoiceAudioBackend? backend})
    : _backend = backend ?? AudioplayersVoiceBackend() {
    calls.addListener(_interrupt);
    _subs.add(
      _backend.onPosition.listen((p) {
        if (_state.activeId == null) return;
        _state = _state.copyWith(position: p);
        notifyListeners();
      }),
    );
    _subs.add(
      _backend.onDuration.listen((d) {
        if (_state.activeId == null) return;
        _state = _state.copyWith(duration: d);
        notifyListeners();
      }),
    );
    _subs.add(
      _backend.onComplete.listen((_) {
        if (_state.activeId == null) return;
        _state = _state.copyWith(playing: false, position: Duration.zero);
        notifyListeners();
      }),
    );
  }

  final VoiceAudioBackend _backend;
  final List<StreamSubscription<Object?>> _subs = [];
  VoicePlaybackState _state = const VoicePlaybackState();
  int _session = 0;
  bool _disposed = false;

  VoicePlaybackState get state => _state;

  /// Starts [id], or pauses/resumes it when it is already the active clip.
  void _interrupt() {
    if (calls.current != null && _state.activeId != null) unawaited(close());
  }

  Future<void> toggle({
    required String id,
    required String chatKey,
    required String title,
    required Future<VoiceSource> Function() loadSource,
  }) async {
    if (calls.current != null) return;
    if (_state.activeId == id) {
      if (_state.loading) return;
      if (_state.playing) {
        _state = _state.copyWith(playing: false);
        notifyListeners();
        await _backend.pause();
      } else {
        if (_state.duration > Duration.zero &&
            _state.position >= _state.duration) {
          await _backend.seek(Duration.zero);
          _state = _state.copyWith(position: Duration.zero);
        }
        _state = _state.copyWith(playing: true, clearError: true);
        notifyListeners();
        try {
          await _backend.resume();
        } catch (e) {
          _state = _state.copyWith(playing: false, error: '$e');
          notifyListeners();
        }
      }
      return;
    }

    final session = ++_session;
    await _backend.stop();
    if (_disposed || session != _session || calls.current != null) return;
    _state = VoicePlaybackState(
      activeId: id,
      chatKey: chatKey,
      title: title,
      loading: true,
      speed: _state.speed,
    );
    notifyListeners();
    try {
      final source = await loadSource();
      if (_disposed || session != _session || calls.current != null) return;
      await _backend.play(source, speed: _state.speed);
      if (_disposed || session != _session || calls.current != null) return;
      _state = _state.copyWith(loading: false, playing: true, clearError: true);
    } catch (e) {
      if (_disposed || session != _session || calls.current != null) return;
      _state = VoicePlaybackState(speed: _state.speed, error: '$e');
    }
    notifyListeners();
  }

  Future<void> seek(Duration position) async {
    if (_state.activeId == null) return;
    final max = _state.duration;
    var target = position;
    if (target < Duration.zero) target = Duration.zero;
    if (max > Duration.zero && target > max) target = max;
    _state = _state.copyWith(position: target);
    notifyListeners();
    try {
      await _backend.seek(target);
    } catch (_) {}
  }

  Future<void> cycleSpeed() async {
    final current = _state.speed;
    var index = kVoiceSpeeds.indexOf(current);
    if (index < 0) index = 0;
    final next = kVoiceSpeeds[(index + 1) % kVoiceSpeeds.length];
    _state = _state.copyWith(speed: next);
    notifyListeners();
    if (_state.activeId != null) {
      try {
        await _backend.setSpeed(next);
      } catch (_) {}
    }
  }

  Future<void> close() async {
    _session++;
    _state = VoicePlaybackState(speed: _state.speed);
    notifyListeners();
    try {
      await _backend.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    calls.removeListener(_interrupt);
    _disposed = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_backend.dispose());
    super.dispose();
  }
}

final voicePlaybackControllerProvider =
    ChangeNotifierProvider<VoicePlaybackController>(
      (ref) => VoicePlaybackController(),
    );

/// Deterministic pseudo-waveform for a voice clip (24–32 bars), like
/// Telegram's cached waveform. Seeded from the message id so a clip looks the
/// same on every rebuild and every device.
List<double> voiceWaveform(String seed, {int bars = 29}) {
  var state = 0x9E3779B9;
  for (final unit in seed.codeUnits) {
    state ^= unit;
    state = (state * 0x85EBCA6B) & 0xFFFFFFFF;
    state ^= state >> 13;
  }
  if (state == 0) state = 0x1234567;
  final out = <double>[];
  for (var i = 0; i < bars; i++) {
    // xorshift32 keeps the sequence deterministic and cheap.
    state ^= (state << 13) & 0xFFFFFFFF;
    state ^= state >> 17;
    state ^= (state << 5) & 0xFFFFFFFF;
    state &= 0xFFFFFFFF;
    final unit = (state & 0xFF) / 255.0;
    final shaped = 0.18 + 0.82 * unit * unit;
    out.add(shaped.clamp(0.12, 1.0));
  }
  return out;
}

/// `m:ss`, used by the bubble and the mini player.
String formatVoiceDuration(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}
