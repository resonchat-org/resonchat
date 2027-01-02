// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/security/vault.dart';

class _StreamOnlyStore extends MediaStore {
  _StreamOnlyStore(this.root) : super(supportDirectory: () async => root);
  final Directory root;

  @override
  Future<Uint8List?> readBytes(String path) =>
      throw StateError('Whole file read');

  @override
  Stream<Uint8List> openRead(String path) async* {
    var first = true;
    await for (final block in super.openRead(path)) {
      yield block;
      if (first) {
        first = false;
        final partial =
            root
                    .listSync()
                    .whereType<Directory>()
                    .singleWhere((d) => d.path.contains('resonchat-view-'))
                    .listSync()
                    .single
                as File;
        expect(await partial.length(), block.length);
      }
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  MediaStore store() => MediaStore(supportDirectory: () async => dir);
  final original = Uint8List.fromList('private photo'.codeUnits);

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
  });

  group('streamed plaintext copies', () {
    late MediaStore media;
    late String source;
    late Uint8List bytes;
    setUp(() async {
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const save = MethodChannel('org.resonchat.resonchat/files');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      messenger.setMockMethodCallHandler(
        save,
        (_) async => '${dir.path}/saved.bin',
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(paths, null);
        messenger.setMockMethodCallHandler(save, null);
      });
      media = _StreamOnlyStore(dir);
      bytes = Uint8List(streamBlockSize + 17)..[streamBlockSize] = 42;
      source = await media.writeBytes(bytes, 'large.bin');
    });

    test(
      'the viewer gets a complete file and the next startup removes it',
      () async {
        final view = File(await media.forViewer(source, 'large.bin'));
        expect(await view.readAsBytes(), bytes);
        await store().initialize();
        expect(view.existsSync(), isFalse);
        expect(await store().readBytes(source), bytes);
      },
    );

    test(
      'saving keeps only the verified public copy and encrypted source',
      () async {
        final saved = File(
          await media.copyToPublic(source, preferredName: 'saved.bin'),
        );
        expect(await saved.readAsBytes(), bytes);
        expect(
          dir.listSync().where((f) => f.path.contains('resonchat-view-')),
          isEmpty,
        );
        await store().initialize();
        expect(saved.existsSync(), isTrue);
        expect(File(source).existsSync(), isTrue);
      },
    );

    test(
      'a missing final tag leaves no partial viewer or public copy',
      () async {
        final file = await File(source).open(mode: FileMode.append);
        await file.truncate((await file.length()) - 1);
        await file.close();
        await expectLater(
          media.forViewer(source, 'broken.bin'),
          throwsFormatException,
        );
        await expectLater(
          media.copyToPublic(source, preferredName: 'broken.bin'),
          throwsFormatException,
        );
        expect(dir.listSync(), hasLength(1));
        expect(File(source).existsSync(), isTrue);
      },
    );
  });

  test('encrypted media survives reopening the store', () async {
    final path = await store().writeBytes(original, 'photo.jpg');
    final encrypted = await File(path).readAsBytes();
    expect(String.fromCharCodes(encrypted), isNot(contains('private photo')));
    expect((await store().inspectMedia(path))?.size, original.length);
    expect(await store().readBytes(path), original);
  });

  test('the same media store cannot reuse a key across lock', () async {
    final media = store();
    final path = await media.writeBytes(original, 'private.png');
    await Vault.instance.change(next: 'abcd');
    await Vault.instance.lock();
    await expectLater(media.readBytes(path), throwsStateError);
    expect(await Vault.instance.unlock('abcd'), isTrue);
    expect(await media.readBytes(path), original);
    await Vault.instance.change(current: 'abcd');
  });

  test('a paused stream cannot cross a lock and unlock', () async {
    final media = store();
    final path = await media.writeStream(
      Stream.fromIterable([original, original]),
      'image',
    );
    final reader = StreamIterator(media.openRead(path));
    expect(await reader.moveNext(), isTrue);
    await Vault.instance.change(next: 'abcd');
    await Vault.instance.lock();
    await Vault.instance.unlock('abcd');
    await Vault.instance.change(current: 'abcd');
    await expectLater(reader.moveNext(), throwsStateError);
    await reader.cancel();
  });

  test('corrupt media cannot be read', () async {
    final path = await store().writeBytes(original, 'photo.jpg');
    final file = File(path);
    final encrypted = await file.readAsBytes();
    encrypted[0] ^= 1;
    await file.writeAsBytes(encrypted);
    expect(await store().inspectMedia(path), isNull);
    expect(await store().readBytes(path), isNull);
  });

  test('files outside the media directory cannot be read or deleted', () async {
    final external = await File('${dir.path}/external').writeAsString('text');
    expect(await store().readBytes(external.path), isNull);
    await store().deletePath(external.path);
    expect(await external.readAsString(), 'text');
  });

  test('interrupted writes leave no partial media file', () async {
    Stream<Uint8List> interrupted() async* {
      yield original;
      throw StateError('source closed');
    }

    await expectLater(
      store().writeStream(interrupted(), 'photo.jpg'),
      throwsStateError,
    );
    final files = dir.list(recursive: true).where((entry) => entry is File);
    expect(await files.isEmpty, isTrue);
  });
}
