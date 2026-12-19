// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/audio_duration.dart';

Uint8List wav({required int byteRate, required int dataBytes}) {
  final b = BytesBuilder();
  b.add('RIFF'.codeUnits);
  b.add([36 + dataBytes, 0, 0, 0]);
  b.add('WAVE'.codeUnits);
  b.add('fmt '.codeUnits);
  b.add([16, 0, 0, 0]);
  final fmt = ByteData(16);
  fmt.setUint16(0, 1, Endian.little); // PCM
  fmt.setUint16(2, 1, Endian.little); // mono
  fmt.setUint32(4, 8000, Endian.little); // sample rate
  fmt.setUint32(8, byteRate, Endian.little);
  fmt.setUint16(12, 1, Endian.little); // block align
  fmt.setUint16(14, 8, Endian.little); // bits per sample
  b.add(fmt.buffer.asUint8List());
  b.add('data'.codeUnits);
  final sz = ByteData(4)..setUint32(0, dataBytes, Endian.little);
  b.add(sz.buffer.asUint8List());
  b.add(Uint8List(dataBytes));
  return b.toBytes();
}

Uint8List mp4({required int timescale, required int duration}) {
  final mvhdPayload = BytesBuilder();
  // version 0 + flags
  mvhdPayload.add([0, 0, 0, 0]);
  // creation + modification (8 bytes)
  mvhdPayload.add(List.filled(8, 0));
  final ints = ByteData(8)
    ..setUint32(0, timescale, Endian.big)
    ..setUint32(4, duration, Endian.big);
  mvhdPayload.add(ints.buffer.asUint8List());
  final mvhd = _box('mvhd', mvhdPayload.toBytes());
  final moov = _box('moov', mvhd);
  final ftyp = _box('ftyp', Uint8List.fromList('M4A '.codeUnits));
  return Uint8List.fromList([...ftyp, ...moov]);
}

Uint8List _box(String type, Uint8List payload) {
  final header = ByteData(4)..setUint32(0, 8 + payload.length, Endian.big);
  return Uint8List.fromList([
    ...header.buffer.asUint8List(),
    ...type.codeUnits,
    ...payload,
  ]);
}

void main() {
  test('parses WAV duration from byte rate and data size', () {
    final bytes = wav(byteRate: 8000, dataBytes: 16000);
    expect(parseAudioDuration(bytes), const Duration(seconds: 2));
  });

  test('parses MP4/M4A mvhd timescale and duration', () {
    final bytes = mp4(timescale: 1000, duration: 3500);
    expect(parseAudioDuration(bytes), const Duration(milliseconds: 3500));
  });

  test('rejects unknown and truncated data', () {
    expect(parseAudioDuration(Uint8List(4)), isNull);
    expect(
      parseAudioDuration(Uint8List.fromList('not audio data'.codeUnits)),
      isNull,
    );
  });
}
