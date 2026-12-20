// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

/// Null means no recognized tag. Throw on malformed containers rather than
/// returning a partly stripped file. Keep chunk offsets and padding intact.
Uint8List? stripMediaTags(Uint8List raw) {
  final data = ByteData.sublistView(raw);
  final length = raw.length;
  String code(int at) => String.fromCharCodes(raw, at, at + 4);
  if (length < 8) return null;
  Uint8List? result;
  void erase(int start, int end, String marker) {
    final copy = result ??= Uint8List.fromList(raw);
    copy.setRange(start, start + 4, marker.codeUnits);
    copy.fillRange(start + 4, end, 0);
  }

  if (code(4) == 'ftyp') {
    // In HEIF and AVIF, meta describes the actual image items.
    if (length >= 12 &&
        const {
          'mif1',
          'msf1',
          'heic',
          'heix',
          'hevc',
          'hevx',
          'avif',
          'avis',
        }.contains(code(8))) {
      return null;
    }
    void boxes(int start, int end, int depth) {
      if (depth > 8) throw const FormatException();
      for (int i = start; i < end;) {
        if (end - i < 8) throw const FormatException();
        final size = data.getUint32(i);
        final type = code(i + 4);
        final header = size == 1 ? 16 : 8;
        if (i + header > end) throw const FormatException();
        if (size == 1 && data.getUint32(i + 8) != 0) {
          throw const FormatException();
        }
        final n = size == 1
            ? data.getUint32(i + 12)
            : size == 0
            ? end - i
            : size;
        if (n < header || n > end - i) throw const FormatException();
        if (const {'moov', 'trak', 'mdia', 'minf', 'stbl'}.contains(type)) {
          boxes(i + header, i + n, depth + 1);
        } else if (const {
          'udta',
          'meta',
          '©xyz',
          'loci',
          'XMP_',
        }.contains(type)) {
          erase(i + 4, i + n, 'free');
          if (header == 16) result!.setRange(i + 8, i + 16, raw, i + 8);
        }
        i += n;
      }
    }

    boxes(0, length, 0);
  } else if (length >= 12 && code(0) == 'RIFF' && code(8) == 'WAVE') {
    for (int i = 12; i < length;) {
      if (i + 8 > length) throw const FormatException();
      final n = data.getUint32(i + 4, Endian.little);
      if (n > length - i - 8) throw const FormatException();
      if (const {
            'bext',
            'iXML',
            'axml',
            'ID3 ',
            'id3 ',
            '_PMX',
          }.contains(code(i)) ||
          (code(i) == 'LIST' && n >= 4 && code(i + 8) == 'INFO')) {
        erase(i, i + 8 + n, 'JUNK');
        result!.setRange(i + 4, i + 8, raw, i + 4);
      }
      i += 8 + n + n % 2;
    }
  } else if (code(0).startsWith('ID3') ||
      (raw[0] == 255 && raw[1] & 224 == 224)) {
    var start = 0, end = length;
    while (start + 10 <= length && code(start).startsWith('ID3')) {
      if (raw[start + 3] < 2 || raw[start + 3] > 4) {
        throw const FormatException();
      }
      var size = 0;
      for (int i = start + 6; i < start + 10; i++) {
        if (raw[i] > 127) throw const FormatException();
        size = size * 128 + raw[i];
      }
      start +=
          10 +
          size +
          (raw[start + 3] == 4 && raw[start + 5] & 16 != 0 ? 10 : 0);
    }
    if (length >= 128 && code(length - 128).startsWith('TAG')) end -= 128;
    if (start >= end) throw const FormatException();
    if (start != 0 || end != length) return raw.sublist(start, end);
  }
  return result;
}
