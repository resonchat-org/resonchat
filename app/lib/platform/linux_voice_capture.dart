// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:record/record.dart';

import 'package:resonchat/platform/linux_cli_io.dart';
import 'package:resonchat/platform/linux_cli_types.dart';

/// The first PCM block commits a take to one source, even if it is silent.
/// Return a stop callback only once that source is actually delivering data.
Future<StopCapture?> startLinuxVoiceCapture(
  RecordConfig config,
  String path, {
  Future<void>? cancelled,
  Future<String?> Function(String) lookup = linuxCliPath,
  Duration startupTimeout = const Duration(seconds: 2),
}) async {
  if (!Platform.isLinux) return null;
  final ffmpeg = await lookup('ffmpeg');
  if (ffmpeg == null) throw MissingLinuxCli(const ['ffmpeg']);
  final format = [
    '--rate=${config.sampleRate}',
    '--channels=${config.numChannels}',
  ];
  final sources = {
    'pw-record': ['--raw', '--format=s16', ...format, '--latency=100ms', '-'],
    'parecord': ['--raw', '--format=s16le', ...format, '--latency-msec=100'],
  };
  var released = false;
  final release = cancelled?.then((_) {
    released = true;
    return false;
  });
  ProcessException? failure;
  for (final entry in sources.entries) {
    final binary = await lookup(entry.key);
    if (released) throw StateError('Recording cancelled');
    if (binary == null) continue;
    final Process capture;
    try {
      capture = await Process.start(
        binary,
        entry.value,
        environment: {'LC_ALL': 'C'},
      );
    } on ProcessException catch (e) {
      if (e.errorCode == 13 || e.errorCode == 1) rethrow;
      failure = e;
      continue;
    }
    // Drain stderr throughout the take, retaining only startup diagnostics.
    final errors = StringBuffer();
    final drained = capture.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((line) {
          if (errors.length < 4096) errors.write(line);
        });
    final pcm = StreamIterator(capture.stdout);
    StopCapture? stop;
    try {
      if (await Future.any<bool>([pcm.moveNext(), ?release])
          .timeout(startupTimeout, onTimeout: () => false)) {
        stop = await _encode(capture, pcm, ffmpeg, config, path);
        return stop;
      }
    } finally {
      // Once encoding starts, the stop callback owns the process and stream.
      if (stop == null) {
        await _terminate(capture);
        await pcm.cancel();
      }
    }
    if (released) throw StateError('Recording cancelled');
    await drained;
    final reason = errors.toString().trim();
    final error = ProcessException(
      binary,
      entry.value,
      reason.isEmpty ? 'No audio input' : reason,
    );
    if (RegExp(
      'permission denied|access denied|not permitted|not authorized',
      caseSensitive: false,
    ).hasMatch(reason)) {
      throw error;
    }
    failure = error;
  }
  throw failure ?? MissingLinuxCli(sources.keys.toList());
}

Future<void> _terminate(Process process) async {
  process.kill();
  await process.exitCode.timeout(
    const Duration(seconds: 1),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return process.exitCode;
    },
  );
}

Future<StopCapture> _encode(
  Process capture,
  StreamIterator<List<int>> pcm,
  String ffmpeg,
  RecordConfig config,
  String path,
) async {
  final encoder = await Process.start(ffmpeg, [
    '-nostdin',
    '-loglevel',
    'error',
    '-f',
    's16le',
    '-ar',
    '${config.sampleRate}',
    '-ac',
    '${config.numChannels}',
    '-i',
    'pipe:0',
    '-c:a',
    'aac',
    '-b:a',
    '${config.bitRate}',
    '-y',
    path,
  ]);
  unawaited(encoder.stdout.drain<void>());
  unawaited(encoder.stderr.drain<void>());
  var stopping = false;
  // Observe the source independently. FFmpeg can finish successfully even
  // after a disconnected microphone and may still be flushing on release.
  final stoppedByUser = capture.exitCode.then((_) => stopping);
  Stream<List<int>> samples() async* {
    do {
      yield pcm.current;
    } while (await pcm.moveNext());
  }

  Future<bool> finish() async {
    try {
      await samples().pipe(encoder.stdin);
      return await encoder.exitCode == 0 && await stoppedByUser;
    } catch (_) {
      await _terminate(encoder);
      return false;
    } finally {
      await pcm.cancel();
    }
  }

  final result = finish();
  unawaited(
    encoder.exitCode.then((_) {
      if (!stopping) capture.kill(ProcessSignal.sigkill);
    }),
  );
  return () async {
    stopping = true;
    await _terminate(capture);
    if (!await result.timeout(
      const Duration(seconds: 5),
      onTimeout: () async {
        await _terminate(encoder);
        return false;
      },
    )) {
      throw StateError('Voice recording failed');
    }
    return path;
  };
}
