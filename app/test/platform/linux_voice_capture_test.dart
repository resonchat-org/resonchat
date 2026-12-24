// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

import 'package:resonchat/platform/linux_cli_types.dart';
import 'package:resonchat/platform/linux_voice_capture.dart';
import 'package:resonchat/platform/voice_mic_check_io.dart';

void main() {
  if (!Platform.isLinux) return;
  late Directory dir;
  late File output;
  final tools = <String, String>{};
  final tried = <String>[];

  Future<void> tool(String name, String script) async {
    final path = '${dir.path}/$name';
    await File(path).writeAsString('#!/bin/sh\n$script\n');
    await Process.run('chmod', ['+x', path]);
    tools[name] = path;
  }

  Future<String?> lookup(String name) async {
    tried.add(name);
    return tools[name];
  }

  Future<StopCapture> start({Future<void>? cancelled}) async =>
      (await startLinuxVoiceCapture(
        const RecordConfig(numChannels: 1, sampleRate: 44100),
        output.path,
        cancelled: cancelled,
        lookup: lookup,
        startupTimeout: const Duration(milliseconds: 500),
      ))!;

  setUp(() async {
    tools.clear();
    tried.clear();
    dir = await Directory.systemTemp.createTemp('voice-capture-');
    output = File('${dir.path}/test.m4a');
    // Pass test bytes through unchanged. Never open a microphone.
    await tool('ffmpeg', r'for arg do :; done; exec cat > "$arg"');
  });
  tearDown(() => dir.delete(recursive: true));

  test('PipeWire alone is enough and preserves the first bytes', () async {
    await tool('pw-record', 'printf first; exec sleep 10');
    final stop = await start();
    expect(await stop(), output.path);
    expect(await output.readAsString(), 'first');
    expect(tried, isNot(contains('parecord')));
  });

  for (final command in [null, 'exit 1', 'exec sleep 10']) {
    test(
      'PulseAudio fallback when PipeWire is ${command ?? "missing"}',
      () async {
        if (command != null) await tool('pw-record', command);
        await tool('parecord', 'printf fallback; exec sleep 10');
        final stop = await start();
        await stop();
        expect(await output.readAsString(), 'fallback');
      },
    );
  }

  test('permission denial stops capture without retrying', () async {
    await tool('pw-record', 'echo "Permission denied" >&2; exit 1');
    await expectLater(start(), throwsA(isA<ProcessException>()));
    expect(tried, isNot(contains('parecord')));
  });

  test(
    'release during startup cancels without trying a second source',
    () async {
      await tool('pw-record', 'exec sleep 10');
      final release = Completer<void>();
      final attempt = start(cancelled: release.future);
      release.complete();
      await expectLater(attempt, throwsStateError);
      expect(tried, isNot(contains('parecord')));
    },
  );

  test('an encoder failure never restarts capture', () async {
    await tool('pw-record', 'printf first; exec sleep 10');
    await tool('ffmpeg', 'exit 1');
    final stop = await start();
    await expectLater(stop(), throwsStateError);
    expect(tried, isNot(contains('parecord')));
  });

  test('a disconnected source cannot pass as a finished recording', () async {
    await tool('pw-record', 'printf first; exit 1');
    // The encoder still has output to flush after the source exits.
    await tool(
      'ffmpeg',
      'cat > "${output.path}"; touch "${dir.path}/eof"; sleep 0.2',
    );
    final stop = await start();
    final eof = File('${dir.path}/eof');
    while (!await eof.exists()) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await expectLater(stop(), throwsStateError);
    expect(tried, isNot(contains('parecord')));
  });

  test('a working wpctl needs no other probe', () async {
    await tool('wpctl', 'echo "Volume: 0.50"');
    expect((await probeLinuxMicMute(lookup: lookup)).muted, isFalse);
    expect(tried, ['wpctl']);
  });

  test('only report missing mic tools if both are absent', () async {
    expect((await probeLinuxMicMute(lookup: lookup)).missingCli, [
      'wpctl',
      'pactl',
    ]);
    await tool('wpctl', 'exit 1');
    final unavailable = await probeLinuxMicMute(lookup: lookup);
    expect(unavailable.muted, isNull);
    expect(unavailable.missingCli, isEmpty);
    await tool('pactl', 'echo "Mute: yes"');
    expect((await probeLinuxMicMute(lookup: lookup)).muted, isTrue);
  });

  test('reports missing recorders', () async {
    await expectLater(start(), throwsA(isA<MissingLinuxCli>()));
  });
}
