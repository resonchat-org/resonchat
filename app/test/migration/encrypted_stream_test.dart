// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:archive/archive.dart' show GZipEncoder;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';

void main() {
  if (kIsWeb) {
    test(
      'browser keeps independent handles for same-name attachments',
      () async {
        final cache = MediaStore();
        final bytes = Uint8List(streamBlockSize + 1)..last = 63;
        final path = await cache.writeStream(
          splitBlocks(Stream.value(bytes)),
          'attachment',
        );
        final second = await cache.writeStream(
          Stream.value(Uint8List(1)),
          'attachment',
        );
        expect(second, isNot(path));
        final blocks = await cache.openRead(path).toList();
        expect(blocks.first.length, streamBlockSize);
        expect(blocks.last.single, 63);
        await cache.deletePaths([path, second]);
        expect(cache.existsSync(path), isFalse);
      },
    );
  }

  test('encrypted staging reopens and inflates on demand', () async {
    final key = SecretKeyData.random(length: 32);
    final data = Uint8List(1024 * 1024)..last = 42;
    final zipped = const GZipEncoder().encodeBytes(data);
    final staged = await stageMigration(
      sealBlocks(splitBlocks(Stream.value(zipped), size: 127), key, const []),
    );
    addTearDown(staged.delete);
    for (var n = 0; n < 2; n++) {
      final reader = ByteReader(staged.read());
      try {
        final output = BytesBuilder(copy: false);
        await for (final part in inflateMigration(
          openBlocks(reader, key, const []),
        )) {
          output.add(part);
        }
        expect(output.length, data.length);
        expect(output.takeBytes().last, 42);
      } finally {
        await reader.cancel();
      }
    }
  });

  test(
    'single-tag backups span buffers and arbitrary read boundaries',
    () async {
      final key = SecretKeyData.random(length: 32);
      final aad = Uint8List.fromList([42]);
      final plain = Uint8List(streamBlockSize + 13);
      plain.last = 99;
      final box = await AesGcm.with256bits().encrypt(
        plain,
        secretKey: key,
        aad: aad,
      );
      final encoded = box.concatenation(nonce: false);
      final source = splitBlocks(Stream.value(encoded), size: 8191);
      final restored = BytesBuilder(copy: false);
      await for (final block in decryptGcmStream(
        source,
        key,
        Uint8List.fromList(box.nonce),
        aad,
      )) {
        restored.add(block);
      }
      expect(restored.takeBytes(), plain);
    },
  );

  test(
    'transport fragmentation, order, lengths, tags and final marker',
    () async {
      final key = SecretKeyData.random(length: 32);
      const header = [1, 2];
      final plain = [
        Uint8List.fromList([1, 2, 3]),
        Uint8List.fromList([4]),
      ];
      final frames = await sealBlocks(
        Stream.fromIterable(plain),
        key,
        header,
      ).toList();
      Future<List<Uint8List>> read(List<Uint8List> frames) async {
        final source = Stream.fromIterable(
          frames.expand((b) => b.map((v) => Uint8List.fromList([v]))),
        );
        final reader = ByteReader(source);
        try {
          return await openBlocks(reader, key, header).toList();
        } finally {
          await reader.cancel();
        }
      }

      expect(await read(frames), plain);
      final [first, second, end] = frames;
      for (final invalid in [
        [first, second],
        [first, second, end, end],
        [first, second, end.sublist(0, 19)],
        [
          Uint8List.fromList([255, 255, 255, 255]),
        ],
      ]) {
        await expectLater(read(invalid), throwsFormatException);
      }
      for (final invalid in [
        [second, first, end],
        [first, first, end],
        [first, end],
        [first, second, end.sublist(0)..last ^= 1],
      ]) {
        await expectLater(
          read(invalid),
          throwsA(isA<SecretBoxAuthenticationError>()),
        );
      }
    },
  );
}
