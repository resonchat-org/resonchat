// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/media_store.dart';

class MediaThumbnail {
  const MediaThumbnail(
    this.bytes, {
    this.animated = false,
    this.width,
    this.height,
    this.durationMs,
    this.size,
  });
  final Uint8List bytes;
  final bool animated;
  final int? width, height, durationMs, size;
}

/// Encrypted media handles are immutable and unique per write. Replacing the
/// file changes the key, even if the message and filename stay the same.
class MediaCacheDao extends DatabaseAccessor<AccountDatabase> {
  MediaCacheDao(super.db, {MediaStore? media}) : _media = media ?? mediaStore;
  final MediaStore _media;
  final _pending = <String, Future<MediaThumbnail?>>{};
  final _scans = <String, Future<MediaFacts?>>{};
  int _revision = 0;

  void invalidateThumbnails() {
    _revision++;
    _pending.clear();
  }

  /// Scans only fill gaps. Playback can supply a more accurate duration
  /// while a scan or a thumbnail request is still in progress.
  Future<void> record(
    String path, {
    int? size,
    int? durationMs,
    int? width,
    int? height,
  }) => customStatement(
    '''UPDATE message_downloads SET size=coalesce(?,size),
      duration_ms=coalesce(duration_ms,?),width=coalesce(?,width),
      height=coalesce(?,height) WHERE path=?''',
    [size, durationMs, width, height, path],
  );

  Future<void> rememberDuration(String path, Duration duration) async {
    if (path.isEmpty || duration.inMilliseconds <= 0) return;
    try {
      await customStatement(
        'UPDATE message_downloads SET duration_ms=? WHERE path=?',
        [duration.inMilliseconds, path],
      );
    } catch (error, stack) {
      Logger('MediaCache').warning('Duration write failed', error, stack);
    }
  }

  Future<int?> _metadata(String path, {required bool duration}) async {
    if (!_media.existsSync(path)) return null;
    final table = attachedDatabase.messageDownloads;
    final column = duration ? table.durationMs : table.size;
    final row =
        await (selectOnly(table)
              ..addColumns([column])
              ..where(table.path.equals(path))
              ..limit(1))
            .getSingleOrNull();
    final value = row?.read(column);
    if (value != null) return value;
    final facts = await _scans.putIfAbsent(
      path,
      () => _scan(path).whenComplete(() {
        _scans.remove(path);
      }),
    );
    return duration ? facts?.durationMs : facts?.size;
  }

  Future<MediaFacts?> _scan(String path) async {
    final facts = await _media.inspectMedia(path);
    if (facts != null) {
      await record(path, size: facts.size, durationMs: facts.durationMs);
    }
    return facts;
  }

  Future<int?> size(String path) => _metadata(path, duration: false);

  Future<Duration?> duration(String path) async {
    final ms = await _metadata(path, duration: true);
    return ms == null || ms <= 0 ? null : Duration(milliseconds: ms);
  }

  Future<MediaThumbnail?> thumbnail(
    String path,
    Future<MediaThumbnail?> Function() generate,
  ) {
    final existing = _pending[path];
    if (existing != null) return existing;
    final revision = _revision;
    return _pending[path] = _thumbnail(path, generate, revision).whenComplete(
      () {
        if (revision == _revision) _pending.remove(path);
      },
    );
  }

  Future<MediaThumbnail?> _thumbnail(
    String path,
    Future<MediaThumbnail?> Function() generate,
    int revision,
  ) async {
    if (!_media.existsSync(path)) return null;
    try {
      final cached = await customSelect(
        'SELECT bytes,animated FROM media_thumbnails WHERE path=?',
        variables: [Variable(path)],
      ).getSingleOrNull();
      if (cached != null) {
        return MediaThumbnail(
          cached.read<Uint8List>('bytes'),
          animated: cached.read<bool>('animated'),
        );
      }
    } catch (error, stack) {
      Logger('MediaCache').warning('Thumbnail lookup failed', error, stack);
    }
    final image = await generate();
    if (image == null ||
        image.bytes.isEmpty ||
        revision != _revision ||
        !_media.existsSync(path)) {
      return image;
    }
    try {
      await transaction(() async {
        if (revision != _revision) return;
        await record(
          path,
          width: image.width,
          height: image.height,
          size: image.size,
          durationMs: image.durationMs,
        );
        final inserted = await customUpdate(
          '''INSERT OR REPLACE INTO media_thumbnails(path,bytes,animated)
          SELECT ?,?,? WHERE EXISTS (SELECT 1 FROM message_downloads WHERE path=?)''',
          variables: [
            Variable(path),
            Variable(image.bytes),
            Variable(image.animated),
            Variable(path),
          ],
        );
        if (inserted > 0) attachedDatabase.onCacheWrite?.call();
      });
    } catch (error, stack) {
      Logger('MediaCache').warning('Thumbnail write failed', error, stack);
    }
    return image;
  }
}
