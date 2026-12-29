// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/ui_features/chat/media/photo_editor.dart';
import 'package:resonchat/untracker/media_metadata.dart';

void main() {
  test('MP4 tags become padding without moving media offsets', () {
    List<int> box(String type, List<int> payload) => [
      0,
      0,
      0,
      8 + payload.length,
      ...type.codeUnits,
      ...payload,
    ];
    final bytes = Uint8List.fromList([
      ...box('ftyp', []),
      ...box('moov', box('udta', 'GPS'.codeUnits)),
      ...box('mdat', [1, 2]),
    ]);
    final result = stripMediaTags(bytes)!;
    expect(result.length, bytes.length);
    expect(String.fromCharCodes(result), isNot(contains('GPS')));
    expect(result.sublist(result.length - 10), box('mdat', [1, 2]));
    expect(stripMediaTags(result), isNull);
    bytes[3] = 255;
    expect(() => stripMediaTags(bytes), throwsFormatException);
  });

  test('does not erase required HEIF item metadata', () {
    final bytes = Uint8List.fromList([
      0,
      0,
      0,
      12,
      ...'ftypheic'.codeUnits,
      0,
      0,
      0,
      8,
      ...'meta'.codeUnits,
    ]);
    expect(stripMediaTags(bytes), isNull);
  });

  test('crop and quality preserve aspect ratio and change the file type', () {
    final source = (
      bytes: img.encodePng(img.Image(width: 2600, height: 40)),
      name: 'photo.png',
    );
    final result = renderPhoto((
      source,
      [
        (tool: PhotoTool.crop, points: const [Offset.zero, Offset(.5, 1)]),
      ],
      PhotoQuality.small,
    ));
    final image = img.decodeJpg(result.bytes)!;
    expect(result.name, 'photo.jpg');
    expect(image.width, 1280);
    expect(image.height, closeTo(39, 1));
  });

  test('ID3 and WAV tags leave frame data intact', () {
    expect(
      stripMediaTags(
        Uint8List.fromList([73, 68, 51, 4, 0, 0, 0, 0, 0, 1, 32, 255, 251]),
      ),
      [255, 251],
    );
    final wav = Uint8List.fromList([
      ...'RIFF'.codeUnits,
      28,
      0,
      0,
      0,
      ...'WAVE'.codeUnits,
      ...'LIST'.codeUnits,
      6,
      0,
      0,
      0,
      ...'INFOxx'.codeUnits,
      ...'data'.codeUnits,
      2,
      0,
      0,
      0,
      1,
      2,
    ]);
    final clean = stripMediaTags(wav)!;
    expect(String.fromCharCodes(clean), isNot(contains('INFO')));
    expect(clean.sublist(26), wav.sublist(26));
    expect(stripMediaTags(clean), isNull);
  });

  test('original stays byte-identical, cover is opaque after rotation', () {
    final input = img.Image(width: 30, height: 20, numChannels: 4)
      ..clear(img.ColorRgba8(240, 210, 120, 255));
    final source = (bytes: img.encodePng(input), name: 'test.png');
    expect(
      renderPhoto((source, [], PhotoQuality.original)).bytes,
      same(source.bytes),
    );
    final covered = renderPhoto((
      source,
      [
        (tool: PhotoTool.cover, points: const [Offset(.2, .2), Offset(.8, .8)]),
        (tool: PhotoTool.rotate, points: const <Offset>[]),
      ],
      PhotoQuality.original,
    ));
    final output = img.decodePng(covered.bytes)!;
    expect(output.width, 20);
    expect(output.getPixel(10, 15).r, 0);
    expect(output.getPixel(10, 15).a, 255);
    expect(output.getPixel(0, 0).r, 240);
  });
}
