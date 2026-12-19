// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Best-effort duration detection for locally stored voice clips before the
// audio plugin loads them: WAV (RIFF fmt/data) and MP4/M4A (moov/mvhd).
// Anything unrecognised returns null and the UI falls back to "Voice message".

import 'dart:typed_data';

Duration? parseAudioDuration(Uint8List bytes, {String mime = ''}) {
  if (bytes.length < 12) return null;
  final dur = _parseWav(bytes) ?? _parseMp4(bytes);
  if (dur == null || dur <= Duration.zero) return null;
  return dur;
}

Duration? _parseWav(Uint8List b) {
  if (String.fromCharCodes(b.sublist(0, 4)) != 'RIFF' ||
      String.fromCharCodes(b.sublist(8, 12)) != 'WAVE') {
    return null;
  }
  var offset = 12;
  int? byteRate;
  int? dataSize;
  final data = ByteData.sublistView(b);
  while (offset + 8 <= b.length) {
    final id = String.fromCharCodes(b.sublist(offset, offset + 4));
    final size = data.getUint32(offset + 4, Endian.little);
    final payload = offset + 8;
    if (id == 'fmt ' && payload + 12 <= b.length) {
      byteRate = data.getUint32(payload + 8, Endian.little);
    } else if (id == 'data') {
      // Clamp to the bytes actually present (streamed / truncated files).
      dataSize = size;
      final available = b.length - payload;
      if (available < dataSize) dataSize = available;
    }
    if (byteRate != null && dataSize != null) break;
    offset = payload + size + (size.isOdd ? 1 : 0);
    if (size <= 0) break;
  }
  if (byteRate == null || byteRate <= 0 || dataSize == null) return null;
  final micros = dataSize * 1000000 ~/ byteRate;
  return Duration(microseconds: micros);
}

Duration? _parseMp4(Uint8List b) {
  final data = ByteData.sublistView(b);
  // Walk top-level boxes looking for `moov`.
  var offset = 0;
  while (offset + 8 <= b.length) {
    var size = data.getUint32(offset, Endian.big);
    final type = String.fromCharCodes(b.sublist(offset + 4, offset + 8));
    var header = 8;
    if (size == 1 && offset + 16 <= b.length) {
      size = data.getUint64(offset + 8, Endian.big);
      header = 16;
    } else if (size == 0) {
      size = b.length - offset;
    }
    if (size < header || offset + size > b.length) break;
    if (type == 'moov') {
      return _parseMoov(b, offset + header, offset + size);
    }
    offset += size;
  }
  return null;
}

Duration? _parseMoov(Uint8List b, int start, int end) {
  final data = ByteData.sublistView(b);
  var offset = start;
  while (offset + 8 <= end) {
    final size = data.getUint32(offset, Endian.big);
    final type = String.fromCharCodes(b.sublist(offset + 4, offset + 8));
    if (size < 8 || offset + size > end) break;
    if (type == 'mvhd') {
      final p = offset + 8;
      if (p + 20 > end) return null;
      final version = b[p];
      int timescale;
      int duration;
      if (version == 1) {
        if (p + 32 > end) return null;
        timescale = data.getUint32(p + 20, Endian.big);
        duration = data.getUint64(p + 24, Endian.big);
      } else {
        timescale = data.getUint32(p + 12, Endian.big);
        duration = data.getUint32(p + 16, Endian.big);
      }
      if (timescale <= 0 || duration <= 0) return null;
      final micros = (duration * 1000000 / timescale).round();
      return Duration(microseconds: micros);
    }
    offset += size;
  }
  return null;
}
