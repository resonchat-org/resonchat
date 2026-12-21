// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

/// Delimit one JSON value at a time. Leave syntax, escaping and number
/// conversion to dart:convert. Delimiters may fall on transport boundaries.
class JsonStream {
  JsonStream(Stream<List<int>> source)
    : _chunks = StreamIterator(utf8.decoder.bind(source));
  final StreamIterator<String> _chunks;
  String _chunk = '';
  int _offset = 0;

  Future<void> close() => _chunks.cancel();

  Future<bool> _fill() async {
    while (_offset == _chunk.length) {
      if (!await _chunks.moveNext()) return false;
      _chunk = _chunks.current;
      _offset = 0;
    }
    return true;
  }

  Future<String?> _peek() async {
    while (await _fill()) {
      final c = _chunk[_offset];
      if (!' \t\r\n'.contains(c)) return c;
      _offset++;
    }
    return null;
  }

  Future<void> _expect(String c) async {
    if (await _peek() != c) {
      throw const FormatException('Unexpected JSON delimiter');
    }
    _offset++;
  }

  Future<void> finish() async {
    if (await _peek() != null) throw const FormatException('Trailing data');
  }

  Future<dynamic> _value() async {
    final text = StringBuffer();
    var quoted = false, escaped = false, depth = 0;
    while (await _fill()) {
      final start = _offset;
      while (_offset < _chunk.length) {
        final c = _chunk.codeUnitAt(_offset);
        if (quoted) {
          if (escaped) {
            escaped = false;
          } else if (c == 92) {
            escaped = true;
          } else if (c == 34) {
            quoted = false;
          }
        } else if (c == 34) {
          quoted = true;
        } else if (c == 123 || c == 91) {
          depth++;
        } else if (depth == 0 && (c == 44 || c == 58 || c == 125 || c == 93)) {
          text.write(_chunk.substring(start, _offset));
          return jsonDecode(text.toString());
        } else if (c == 125 || c == 93) {
          depth--;
        }
        _offset++;
      }
      text.write(_chunk.substring(start));
    }
    throw const FormatException('Incomplete JSON');
  }

  Stream<Map<String, dynamic>> array() async* {
    try {
      await _expect('[');
      if (await _peek() != ']') {
        while (true) {
          yield await _value() as Map<String, dynamic>;
          if (await _peek() == ']') break;
          await _expect(',');
        }
      }
      await _expect(']');
      await finish();
    } finally {
      await close();
    }
  }

  /// The caller consumes each value before requesting the next key.
  Stream<String> keys() async* {
    await _expect('{');
    if (await _peek() != '}') {
      while (true) {
        final key = await _value() as String;
        await _expect(':');
        yield key;
        if (await _peek() == '}') break;
        await _expect(',');
      }
    }
    await _expect('}');
  }

  Future<dynamic> value() => _value();
}
