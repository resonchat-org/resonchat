// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:resonchat/media/attachment_image.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/media_store.dart';

class _Store extends MediaStore {
  _Store(Directory dir) : super(supportDirectory: () async => dir);
  int reads = 0;
  @override
  Stream<Uint8List> openRead(String path) {
    reads++;
    return super.openRead(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const key = (chat: 'room', event: '1');
  late AccountDatabase db;
  late _Store store;
  late MediaCacheDao cache;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    store = _Store(dir);
    db = AccountDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    cache = MediaCacheDao(db, media: store);
  });

  test(
    'known duration needs no size scan and survives later size lookup',
    () async {
      final path = await store.writeBytes(Uint8List(24), 'voice.ogg');
      await db.downloadsDao.put(key, path);
      const duration = Duration(seconds: 3);
      await cache.rememberDuration(path, duration);
      expect(await cache.duration(path), duration);
      expect(store.reads, 0);
      expect(await cache.size(path), 24);
      expect(await cache.duration(path), duration);
      expect(store.reads, 1);
    },
  );

  test('backfills once and retains duration across cache eviction', () async {
    final path = await store.writeBytes(Uint8List.fromList([1, 2, 3]), 'a.ogg');
    await db.downloadsDao.put(key, path);
    expect(await cache.duration(path), isNull);
    expect(await cache.duration(path), isNull);
    expect(await cache.size(path), 3);
    expect(store.reads, 1);
    await cache.rememberDuration(path, const Duration(milliseconds: 3456));
    await cache.record(path, durationMs: 0);
    await CacheGroup.thumbnails.evict(db, 100);
    expect(
      await MediaCacheDao(db, media: store).duration(path),
      const Duration(milliseconds: 3456),
    );
    expect(store.reads, 1);
    final next = await store.writeBytes(Uint8List(4), 'b.wav');
    await db.downloadsDao.put(key, next, facts: (size: 4, durationMs: 2000));
    expect(await cache.duration(next), const Duration(seconds: 2));
    expect(store.reads, 1);
  });

  test(
    'last reference releases preview and replacement resets metadata',
    () async {
      final path = await store.writeBytes(Uint8List(4), 'a.png');
      await db.downloadsDao.put(key, path);
      await db.downloadsDao.put((chat: 'b', event: '2'), path);
      var calls = 0;
      Future<MediaThumbnail> generate() async {
        calls++;
        return MediaThumbnail(Uint8List(32), width: 23, height: 7);
      }

      await Future.wait([
        cache.thumbnail(path, generate),
        cache.thumbnail(path, generate),
      ]);
      await cache.thumbnail(path, generate);
      expect(calls, 1);
      expect(await CacheGroup.thumbnails.usage(db), 32);
      await db.downloadsDao.put(key, 'replacement');
      expect(await CacheGroup.thumbnails.usage(db), 32);
      await db.downloadsDao.removePaths({path});
      expect(await CacheGroup.thumbnails.usage(db), 0);
      expect((await db.select(db.messageDownloads).getSingle()).width, isNull);
      await cache.thumbnail(path, generate);
      expect(await CacheGroup.thumbnails.usage(db), 0);
    },
  );

  test('clearing during generation blocks late writes', () async {
    final path = await store.writeBytes(Uint8List(4), 'a.mp4');
    await db.downloadsDao.put(key, path);
    final ready = Completer<void>();
    final result = Completer<MediaThumbnail>();
    final pending = cache.thumbnail(path, () {
      ready.complete();
      return result.future;
    });
    await ready.future;
    cache.invalidateThumbnails();
    result.complete(MediaThumbnail(Uint8List(10)));
    await pending;
    expect(await CacheGroup.thumbnails.usage(db), 0);
  });

  for (final animated in [true, false]) {
    test(
      'gallery reuses first frame, bubble respects animation=$animated',
      () async {
        final source = img.Image(width: 8, height: 6);
        if (animated) source.addFrame().clear(img.ColorRgb8(255, 0, 0));
        final bytes = img.encodeGif(source);
        final path = await store.writeBytes(bytes, 'photo.gif');
        await db.downloadsDao.put(key, path);
        final grid = await AttachmentImage.load(
          path,
          cache,
          media: store,
          animate: false,
        );
        expect(grid!.original, isFalse);
        final item = await db.select(db.messageDownloads).getSingle();
        expect((item.width, item.height, item.size), (8, 6, bytes.length));
        final bubble = await AttachmentImage.load(path, cache, media: store);
        expect(bubble!.original, animated);
        expect(bubble.bytes, animated ? bytes : grid.bytes);
        expect(store.reads, animated ? 2 : 1);
      },
    );
  }
}
