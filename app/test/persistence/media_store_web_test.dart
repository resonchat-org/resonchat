// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/media_store_web.dart';
import 'package:resonchat/security/vault.dart';

Future<web.FileSystemDirectoryHandle> directory() async {
  final root = await web.window.navigator.storage.getDirectory().toDart;
  return root.getDirectoryHandle('resonchat-media').toDart;
}

void main() {
  test(
    'blocked IndexedDB keeps encrypted attachments in this page only',
    () async {
      MediaStore blocked() =>
          MediaStore(indexedDB: () => throw StateError('denied'));
      final store = blocked();
      await store.initialize();
      final bytes = Uint8List.fromList([1, 2, 3]);
      final path = await store.writeBytes(bytes, 'private');
      expect(store.existsSync(path), isTrue);
      expect(await store.readBytes(path), bytes);
      expect(await blocked().readBytes(path), isNull);
      await store.deletePath(path);
      expect(await store.readBytes(path), isNull);
    },
  );

  for (final opfs in [true, false]) {
    final backend = opfs ? 'OPFS' : 'IndexedDB';
    test(
      '$backend requires an unlocked vault even with a cached file index',
      () async {
        final store = MediaStore(useOpfs: opfs);
        final path = await store.writeBytes(Uint8List.fromList([42]), 'file');
        final vault = Vault.instance;
        await vault.change(next: '1234');
        try {
          await vault.lock();
          await store.clearViewerFiles();
          await expectLater(store.readBytes(path), throwsStateError);
          await expectLater(
            store.writeBytes(Uint8List(1), 'file'),
            throwsStateError,
          );
        } finally {
          await vault.unlock('1234');
          await vault.change(current: '1234');
        }
        expect(await store.readBytes(path), [42]);
        await store.deletePath(path);
      },
    );

    test(
      '$backend persists attachments and deletes only the selected file',
      () async {
        final store = MediaStore(useOpfs: opfs);
        final bytes = Uint8List(streamBlockSize + 7)..fillRange(0, 200, 42);
        final path = await store.writeBytes(bytes, 'private-photo.jpg');
        expect(path, isNot(contains('private-photo')));
        final other = await store.copyLocal(path);
        final reopened = MediaStore();
        await reopened.initialize();
        expect(reopened.existsSync(path), isTrue);
        expect(await reopened.readBytes(path), bytes);
        await reopened.deletePaths([path, path, 'mem://old']);
        final last = MediaStore();
        await last.initialize();
        expect(last.existsSync(path), isFalse);
        expect(await last.readBytes(path), isNull);
        expect(await last.readBytes(other), bytes);
        expect(await last.storedSize(other), greaterThan(bytes.length));
        await last.removeStoredFile(other);
        expect(await last.storedSize(other), isNull);
      },
    );

    test(
      '$backend failed stream cannot publish a partial attachment',
      () async {
        final store = MediaStore(useOpfs: opfs);
        Stream<Uint8List> broken() async* {
          yield Uint8List(42);
          throw StateError('cancelled');
        }

        await expectLater(
          store.writeStream(broken(), 'broken'),
          throwsStateError,
        );
        final path = await store.writeBytes(Uint8List(0), 'empty');
        expect(await MediaStore().readBytes(path), isEmpty);
        await store.deletePath(path);
      },
    );
  }

  test('cleanup forgets a file evicted after the storage scan', () async {
    final store = MediaStore();
    final path = await store.writeBytes(Uint8List(64), 'evicted');
    expect(await store.storedSize(path), isNotNull);
    await (await directory()).removeEntry(path).toDart;
    await store.removeStoredFile(path);
    expect(store.existsSync(path), isFalse);
    final reopened = MediaStore();
    await reopened.initialize();
    expect(reopened.existsSync(path), isFalse);
  });

  test('missing OPFS files stop being advertised as available', () async {
    final store = MediaStore();
    final path = await store.writeBytes(Uint8List(64), 'missing');
    final dir = await directory();
    await dir.removeEntry(path).toDart;
    expect(await store.readBytes(path), isNull);
    expect(store.existsSync(path), isFalse);
    final reopened = MediaStore();
    await reopened.initialize();
    expect(reopened.existsSync(path), isFalse);
  });

  test(
    'OPFS ciphertext does not contain plaintext and tampering fails',
    () async {
      final store = MediaStore();
      final bytes = Uint8List.fromList('private photo content'.codeUnits);
      final path = await store.writeBytes(bytes, 'photo');
      final dir = await directory();
      final handle = await dir.getFileHandle(path).toDart;
      final file = await handle.getFile().toDart;
      final encrypted = (await file.arrayBuffer().toDart).toDart.asUint8List();
      expect(
        String.fromCharCodes(encrypted),
        isNot(contains('private photo content')),
      );
      encrypted[5] ^= 1;
      final out = await handle.createWritable().toDart;
      await out.write(encrypted.toJS).toDart;
      await out.close().toDart;
      expect(await store.readBytes(path), isNull);
      await store.deletePath(path);
    },
  );
}
