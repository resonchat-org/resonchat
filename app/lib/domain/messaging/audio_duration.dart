// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';

Duration? parseAudioDuration(Uint8List bytes, {String mime = ''}) =>
    (AudioDurationReader()..add(bytes)).finish();

/// Read only WAV and MP4/M4A headers, even when the movie header follows
/// the audio payload. Keep counting bytes to reject truncated movies and
/// clamp WAV data lengths to the actual recording.
class AudioDurationReader {
  // Largest header needed is a 64-bit MP4 box with a version 1 mvhd.
  final _header = Uint8List(48);
  late final _data = ByteData.sublistView(_header);
  int _length = 0, _offset = 0, _filled = 0, _needed = 8;
  bool _wav = false, _movie = false, _done = false;
  int? _movieEnd, _rate, _audioStart, _audioSize;
  Duration? _duration;

  void add(Uint8List bytes) {
    final start = _length;
    _length += bytes.length;
    while (!_done && _offset + _filled < _length) {
      final from = _offset + _filled - start;
      final count = math.min(_needed - _filled, bytes.length - from);
      _header.setRange(_filled, _filled + count, bytes, from);
      _filled += count;
      if (_filled < _needed) return;
      _parseHeader();
    }
  }

  void _advance(int size) {
    _offset += size;
    _filled = 0;
    _needed = 8;
  }

  // Browser ByteData does not support getUint64. Reject values outside
  // the exact integer range shared by JS and native runtimes.
  int _wide(int at) {
    final high = _data.getUint32(at);
    if (high > 0x1fffff) return -1;
    return high * 0x100000000 + _data.getUint32(at + 4);
  }

  void _parseHeader() {
    final tag = String.fromCharCodes(_header, 0, 4);
    if (_offset == 0 && tag == 'RIFF') {
      if (_filled < 12) {
        _needed = 12;
        return;
      }
      _wav = String.fromCharCodes(_header, 8, 12) == 'WAVE';
      _done = !_wav;
      _advance(12);
      return;
    }
    if (_wav) {
      final size = _data.getUint32(4, Endian.little);
      if (tag == 'fmt ' && size >= 12) {
        if (_filled < 20) {
          _needed = 20;
          return;
        }
        _rate = _data.getUint32(16, Endian.little);
      } else if (tag == 'data') {
        _audioStart = _offset + 8;
        _audioSize = size;
      }
      _done = size == 0 || (_rate != null && _audioSize != null);
      _advance(8 + size + (size.isOdd ? 1 : 0));
      return;
    }

    final type = String.fromCharCodes(_header, 4, 8);
    var size = _data.getUint32(0);
    final header = size == 1 ? 16 : 8;
    if (_filled < header) {
      _needed = header;
      return;
    }
    if (header == 16) size = _wide(8);
    if (!_movie && type == 'moov' && (size == 0 || size >= header)) {
      _movie = true;
      _movieEnd = size == 0 ? null : _offset + size;
      _advance(header);
      return;
    }
    final end = _offset + size;
    if (size < header ||
        end <= _offset ||
        (_movieEnd != null && end > _movieEnd!)) {
      _done = true;
      return;
    }
    if (!_movie || type != 'mvhd') {
      _advance(size);
      return;
    }
    if (size < header + 20) {
      _done = true;
      return;
    }
    if (_filled < header + 20) {
      _needed = header + 20;
      return;
    }
    final wide = _header[header] == 1;
    if (wide && _filled < header + 32) {
      _done = size < header + 32;
      _needed = header + 32;
      return;
    }
    _done = true;
    final scale = _data.getUint32(header + (wide ? 20 : 12));
    final ticks = wide ? _wide(header + 24) : _data.getUint32(header + 16);
    if (scale > 0 && ticks > 0) {
      final micros = ticks * 1000000.0 / scale;
      if (micros <= 0x1fffffffffffff) {
        _duration = Duration(microseconds: micros.round());
      }
    }
  }

  Duration? finish() {
    if (_wav && _audioStart != null && (_rate ?? 0) > 0) {
      final bytes = math.min(_audioSize!, _length - _audioStart!);
      final micros = bytes * 1000000 ~/ _rate!;
      return micros > 0 ? Duration(microseconds: micros) : null;
    }
    if ((_movieEnd ?? 0) > _length || _duration == Duration.zero) return null;
    return _duration;
  }
}
