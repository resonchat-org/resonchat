// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Hold-to-talk mic capture (Telegram ChatActivityEnterView / MediaController).
// Native: AAC (.m4a). Web: Opus/WebM when available, else WAV.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:record/record.dart';

import 'package:resonchat/platform/linux_cli_types.dart';
import 'package:resonchat/platform/linux_voice_capture.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/linux_voice_capture_stub.dart';
import 'package:resonchat/platform/voice_mic_check_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/voice_mic_check_stub.dart';
import 'package:resonchat/platform/voice_recording_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/voice_recording_web.dart';

/// Telegram discards clips shorter than ~700 ms.
const kMinVoiceMs = 700;

class VoiceClip {
  const VoiceClip({
    required this.bytes,
    required this.fileName,
    required this.mime,
    required this.duration,
  });

  final Uint8List bytes;
  final String fileName;
  final String mime;
  final Duration duration;
}

class _Codec {
  const _Codec({
    required this.encoder,
    required this.extension,
    required this.mime,
  });

  final AudioEncoder encoder;
  final String extension;
  final String mime;
}

/// Thin wrapper around [AudioRecorder] with temp-file / blob lifecycle.
class VoiceRecorder {
  VoiceRecorder() : _rec = AudioRecorder();

  final AudioRecorder _rec;
  ({StopCapture stop, String path, _Codec codec, Stopwatch clock})? _take;
  Completer<void>? _cancelStart;

  Duration get elapsed => _take?.clock.elapsed ?? Duration.zero;

  Future<bool> ensurePermission() => _rec.hasPermission();

  /// Soft-mute probe. See [MicMuteProbe]; never throws.
  static Future<MicMuteProbe> probeSystemMicMute() => probeDefaultMicMute();

  Future<_Codec> _pickCodec() async {
    if (!kIsWeb) {
      return const _Codec(
        encoder: AudioEncoder.aacLc,
        extension: 'm4a',
        mime: 'audio/mp4',
      );
    }
    // Browsers: Opus/WebM on Chrome/Firefox; WAV everywhere as fallback.
    if (await _rec.isEncoderSupported(AudioEncoder.opus)) {
      return const _Codec(
        encoder: AudioEncoder.opus,
        extension: 'webm',
        mime: 'audio/webm',
      );
    }
    return const _Codec(
      encoder: AudioEncoder.wav,
      extension: 'wav',
      mime: 'audio/wav',
    );
  }

  void cancelStart() {
    final pending = _cancelStart;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  Future<void> start() async {
    if (_take != null || _cancelStart != null) return;
    final cancel = _cancelStart = Completer<void>();
    String? path;
    try {
      final codec = await _pickCodec();
      path = await prepareRecordingPath(codec.extension);
      if (cancel.isCompleted) return;
      final config = RecordConfig(
        encoder: codec.encoder,
        bitRate: 64000,
        sampleRate: 44100,
        numChannels: 1,
      );
      final stopLinux = await startLinuxVoiceCapture(
        config,
        path,
        cancelled: cancel.future,
      );
      if (stopLinux == null) await _rec.start(config, path: path);
      _take = (
        stop: stopLinux ?? _rec.stop,
        path: path,
        codec: codec,
        clock: Stopwatch()..start(),
      );
    } catch (_) {
      if (path != null) await discardRecordingPath(path);
      if (!cancel.isCompleted) rethrow;
    } finally {
      _cancelStart = null;
    }
  }

  /// Stops and returns a clip, or null when cancelled / too short / empty.
  Future<VoiceClip?> stop({required bool send}) async {
    final take = _take;
    if (take == null) return null;
    _take = null;
    // Encoder shutdown and file I/O do not count towards the minimum hold.
    final duration = take.clock.elapsed;
    var path = take.path;
    try {
      // Web returns the blob URL here. Native plugins can reuse the input path.
      final output = await take.stop();
      if (output != null && output.isNotEmpty) path = output;
      if (!send || duration.inMilliseconds < kMinVoiceMs || path.isEmpty) {
        return null;
      }
      final bytes = await readRecordingBytes(path);
      if (bytes == null || bytes.isEmpty) return null;
      return VoiceClip(
        bytes: bytes,
        fileName:
            'voice_${DateTime.now().millisecondsSinceEpoch}.${take.codec.extension}',
        mime: take.codec.mime,
        duration: duration,
      );
    } finally {
      await discardRecordingPath(path);
    }
  }

  Future<void> dispose() async {
    try {
      await stop(send: false);
    } catch (_) {}
    await _rec.dispose();
  }
}
