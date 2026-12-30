// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/persistence/media_store_io.dart';
import 'package:resonchat/security/vault.dart';

void main() {
  late Directory dir;
  MediaStore store() => MediaStore(supportDirectory: () async => dir);
  final original = Uint8List.fromList('private photo'.codeUnits);

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
  });

  test('encrypted media survives reopening the store', () async {
    final path = await store().writeBytes(original, 'photo.jpg');
    final encrypted = await File(path).readAsBytes();
    expect(String.fromCharCodes(encrypted), isNot(contains('private photo')));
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
