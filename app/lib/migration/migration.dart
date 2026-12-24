// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:drift/drift.dart' show Variable;
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:vodozemac/vodozemac.dart' as vod;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/migration/ceb.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/history_format.dart';
import 'package:resonchat/migration/history_store.dart';
import 'package:resonchat/migration/json_stream.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/media_store.dart';
import 'package:resonchat/protocols/matrix/store.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';

const _history = {
  'box_rooms',
  matrixMembersBox,
  'box_preload_room_states',
  'box_non_preload_room_states',
  'box_events',
  'box_timeline_fragments',
};
const _device = {
  'box_client',
  'box_account_data',
  'box_to_device_queue',
  'box_room_account_data',
  'box_inbound_group_session',
  'box_inbound_group_sessions_upload_queue',
  'box_outbound_group_session',
  'box_olm_session',
  'box_ssss_cache',
  matrixPresencesBox,
  'box_seen_device_ids',
  'box_seen_device_keys',
  'box_device_keys_list',
  'box_last_sent_olm_messages',
};
const _extra = {matrixProfilesBox, 'box_read_receipts'};
const _published = ['omemo_published_ids', 'omemo2_published_ids'];

/// AccountHub holds the account offline until the consumer finishes saving.
Stream<Uint8List> exportMigration(
  AppDatabase db,
  StoredAccount account,
  String password, {
  bool identity = false,
  bool attachments = false,
  MediaStore? media,
}) => encryptMigration(
  _records(db, account, identity, attachments, media ?? mediaStore),
  password,
);

Stream<Object> _records(
  AppDatabase db,
  StoredAccount account,
  bool identity,
  bool attachments,
  MediaStore cache,
) async* {
  final matrix = account.protocol == ProtocolId.matrix;
  final header = <String, dynamic>{
    'user': account.userId,
    'protocol': account.protocol.name,
    'identity': identity,
    'attachments': attachments,
    'schema': migrationSchemaVersion,
    'appVersion': kMigrationAppVersion,
  };
  if (matrix && identity) {
    // Membership is rebuilt by initial sync. An incremental token would
    // leave unchanged members missing on the destination.
    const fields = [
      'homeserver_url',
      'token',
      'token_expires_at',
      'refresh_token',
      'oidc_client_id',
      'user_id',
      'device_id',
      'device_name',
      'olm_account',
    ];
    final values = await DriftMatrixStore(db)
        .openBox<String>('box_client')
        .getAll(fields);
    header['box_client'] = {
      for (final (i, value) in values.indexed) fields[i]: ?value,
    };
    _checkClient(header, account.userId);
  }
  yield header;
  if (!matrix && identity) {
    final classic = await OmemoDeviceStore.database(
      account.id,
      db,
    ).migrationSnapshot();
    final pq = await Omemo2DeviceStore.database(
      account.id,
      db,
    ).migrationSnapshot();
    if (classic == null && pq == null) throw StateError('No device identity');
    yield <String, dynamic>{
      'devices': {
        'classic': classic,
        'pq': pq,
        for (final key in _published) key: await db.metaValue(key),
      },
    };
    var cursor = 0;
    while (true) {
      final pins = await db
          .customSelect(
            'SELECT rowid AS n,* FROM omemo2_pq_pins WHERE rowid>? ORDER BY rowid LIMIT 128',
            variables: [Variable(cursor)],
          )
          .get();
      if (pins.isEmpty) break;
      cursor = pins.last.read<int>('n');
      yield <String, dynamic>{
        'pins': [
          for (final row in pins)
            [
              row.data['bare_jid'],
              row.data['classical_fingerprint'],
              base64Encode(row.read<Uint8List>('pq_ik')),
            ],
        ],
      };
    }
  }
  await for (final page in historyPages(db)) {
    final paths = <int, String>{
      if (attachments && !matrix)
        for (final (i, path) in page.paths.indexed)
          if (path.isNotEmpty && cache.existsSync(path)) i: path,
    };
    yield <String, dynamic>{
      'history': encodeHistory(
        tables: {page.table: page.rows},
        appVersion: kMigrationAppVersion,
        accountJid: account.userId,
      ),
      if (paths.isNotEmpty) 'media': paths.keys.toList(),
    };
    for (final path in paths.values) {
      yield* attachmentBlocks(cache.openRead(path));
      yield <String, dynamic>{'endFile': true};
    }
  }
  if (!matrix) return;
  // Keep SDK caches readable for FluffyChat imports, but don't even page
  // through their contents when writing our own migration.
  final boxesToExport = {..._history, ..._extra, if (identity) ..._device}
    ..removeAll({'box_client', ...matrixCacheBoxes});
  final placeholders = List.filled(boxesToExport.length, '?').join(',');
  final mediaFilter = attachments ? " OR bucket GLOB 'media:!*'" : '';
  for (final table in ['matrix_state', 'matrix_events']) {
    String? bucket, key;
    while (true) {
      final rows = await db
          .customSelect(
            'SELECT bucket,key,value FROM $table '
            'WHERE (bucket IN ($placeholders)$mediaFilter) '
            "${bucket == null ? '' : 'AND (bucket,key) > (?,?)'} ORDER BY bucket,key LIMIT 128",
            variables: [
              for (final box in boxesToExport) Variable(box),
              if (bucket != null) ...[Variable(bucket), Variable(key!)],
            ],
          )
          .get();
      if (rows.isEmpty) break;
      final boxes = <String, Json>{};
      for (final row in rows) {
        bucket = row.read<String>('bucket');
        key = row.read<String>('key');
        if (boxesToExport.contains(bucket)) {
          (boxes[bucket] ??= {})[key] = jsonDecode(row.read<String>('value'));
        } else if (attachments && bucket.startsWith('media:!')) {
          final path = jsonDecode(row.read<String>('value')) as String;
          if (!cache.existsSync(path)) continue;
          yield <String, dynamic>{
            'file': [bucket, key],
          };
          yield* attachmentBlocks(cache.openRead(path));
          yield <String, dynamic>{'endFile': true};
        }
      }
      if (boxes.isNotEmpty) yield <String, dynamic>{'matrix': boxes};
    }
  }
}

void _checkClient(Json matrix, String user) {
  final client = matrix['box_client'] as Map;
  if (client['user_id'] != user ||
      [
        'token',
        'device_id',
        'olm_account',
        'homeserver_url',
      ].any((k) => client[k] is! String || (client[k] as String).isEmpty)) {
    throw const FormatException();
  }
}

Future<void> _validateMatrix(
  DriftMatrixStore store,
  Json matrix,
  StoredAccount account,
) async {
  _checkClient(matrix, account.userId);
  final local = await store.openBox<String>('box_client').get('homeserver_url');
  String canonical(String url) => url.replaceFirst(RegExp(r'/$'), '');
  if (local == null ||
      canonical(local) !=
          canonical(matrix['box_client']['homeserver_url'] as String)) {
    throw const FormatException();
  }
  // Validate the imported account before the SDK clears the current one.
  final pickle = matrix['box_client']['olm_account'] as String;
  try {
    vod.Account.fromPickleEncrypted(
      pickle: pickle,
      pickleKey: account.userId.toPickleKey(),
    );
  } catch (_) {
    vod.Account.fromOlmPickleEncrypted(
      pickle: pickle,
      pickleKey: utf8.encode(account.userId),
    );
  }
}

Future<int> _mergeBoxes(
  DriftMatrixStore store,
  Json matrix,
  bool identity,
) async {
  var count = 0;
  for (final bucket in matrix.keys) {
    if (bucket == 'box_client' ||
        !(_history.contains(bucket) ||
            _extra.contains(bucket) ||
            (identity && _device.contains(bucket)))) {
      throw const FormatException();
    }
    final box = store.openBox<dynamic>(bucket);
    for (final e in ((matrix[bucket] ?? {}) as Map).entries) {
      if (!identity) {
        final existing = await box.get(e.key);
        if (bucket == 'box_timeline_fragments') {
          // SDK timelines are newest-first. Keep the live order and append
          // older history. Never turn a migration into a send request.
          if (!(e.key as String).endsWith('|')) continue;
          await box.put(
            e.key,
            <String>{
              ...List<String>.from(existing ?? const []),
              ...List<String>.from(e.value),
            }.toList(),
          );
          continue;
        }
        if (existing != null) continue;
      }
      await box.put(e.key, e.value);
      count++;
    }
  }
  return count;
}

Future<void> _restoreDevices(
  AppDatabase db,
  StoredAccount account,
  Json devices,
) async {
  final classic = OmemoDeviceStore.database(account.id, db);
  final pq = Omemo2DeviceStore.database(account.id, db);
  final a = devices['classic'] as Json?;
  final b = devices['pq'] as Json?;
  if (a == null && b == null) throw const FormatException();
  if (a != null) {
    if ((await classic.restoreSnapshot(a)).jid != account.userId) {
      throw const FormatException();
    }
    await classic.saveSnapshot(a);
  }
  if (b != null) {
    if (pq.restoreSnapshot(b).device.jid != account.userId) {
      throw const FormatException();
    }
    await pq.saveSnapshot(b);
  }
  for (final key in _published) {
    if (key == _published.first ? a == null : b == null) continue;
    if (devices[key] != null) {
      await db.setMetaValue(key, devices[key]);
    } else {
      await db.deleteMetaValue(key);
    }
  }
}

// The FluffyChat SDK emits box_client first, then independent box maps.
Stream<Json> _fluffy(Stream<Uint8List> source) async* {
  final input = JsonStream(source);
  final seen = <String>{};
  try {
    await for (final box in input.keys()) {
      if (seen.isEmpty && box != 'box_client' || !seen.add(box)) {
        throw const FormatException();
      }
      if (box == 'box_client') {
        final client = await input.value() as Json;
        yield {
          'user': client['user_id'] as String,
          'protocol': 'matrix',
          'identity': true,
          'box_client': client,
        };
        continue;
      }
      await for (final key in input.keys()) {
        final value = await input.value();
        if (_device.contains(box) ||
            _history.contains(box) ||
            _extra.contains(box)) {
          yield {
            'matrix': {
              box: {key: value},
            },
          };
        }
      }
    }
    await input.finish();
    if (!seen.containsAll(_device) ||
        !seen.containsAll(_history.difference({'box_events'}))) {
      throw const FormatException();
    }
  } finally {
    await input.close();
  }
}

/// Streams a single account migration after the user selects a destination.
///
/// Only the header is read before the user accepts the migration.
class MigrationInput {
  MigrationInput._(this.header, this._records, this._format);
  final MigrationFormat _format;
  final Json header;
  final StreamIterator<Object> _records;

  /// Reads the first record from [source] and checks native format
  /// compatibility.
  ///
  /// Call [close] if the user cancels before [restore].
  static Future<MigrationInput> open(
    Stream<Uint8List> source,
    String password, {
    MigrationFormat format = MigrationFormat.native,
  }) async {
    final records = StreamIterator<Object>(switch (format) {
      MigrationFormat.native => openMigration(source, password),
      MigrationFormat.fluffy => _fluffy(source),
      MigrationFormat.ceb => cebRows(source, password),
      MigrationFormat.megolm => throw const FormatException(),
    });
    try {
      if (!await records.moveNext()) throw const FormatException();
      final header = records.current as Json;
      if (format == MigrationFormat.native &&
          (header['appVersion'] != kMigrationAppVersion ||
              header['schema'] != migrationSchemaVersion ||
              header['identity'] is! bool ||
              header['attachments'] is! bool)) {
        throw const FormatException();
      }
      return MigrationInput._(header, records, format);
    } catch (_) {
      await records.cancel();
      rethrow;
    }
  }

  bool _consumed = false;

  Future<void> close() {
    _consumed = true;
    return _records.cancel();
  }

  Stream<Uint8List> _attachment() async* {
    if (header['attachments'] != true) throw const FormatException();
    while (await _records.moveNext()) {
      final item = _records.current;
      if (item is Uint8List) {
        yield item;
        continue;
      }
      if (item is Json && item['endFile'] == true) return;
      throw const FormatException();
    }
    throw const FormatException('Missing attachment end');
  }

  /// Consumes this input once and merges its records into [db] for [account].
  ///
  /// Throws [StateError] on reuse and [FormatException] for an account
  /// mismatch. A failed transaction also removes attachments written during
  /// this import.
  Future<int> restore(
    AppDatabase db,
    StoredAccount account, {
    MediaStore? media,
  }) async {
    // Never clear a Matrix store for an already drained or closed input.
    if (_consumed) throw StateError('Migration input already consumed');
    _consumed = true;
    if (header['user'] != account.userId ||
        header['protocol'] != account.protocol.name) {
      await close();
      throw const FormatException();
    }
    final cache = media ?? mediaStore;
    final written = <String>{};
    Future<String> save([Stream<Uint8List>? chunks]) async {
      final path = await cache.writeStream(
        chunks ?? _attachment(),
        'attachment',
      );
      written.add(path);
      return path;
    }

    // A path can outlive its file, particularly across browser sessions.
    bool hasFile(String? path) =>
        path != null && path.isNotEmpty && cache.existsSync(path);

    Future<String?> restoreFile(String? existing) async {
      if (!hasFile(existing)) return save();
      await _attachment().drain<void>();
      return null;
    }

    final matrix = account.protocol == ProtocolId.matrix;
    final identity = header['identity'] == true;
    try {
      return await db.transaction(() async {
        if (_format == MigrationFormat.ceb) {
          return importCeb(db, header, _records, save, (path) async {
            await cache.deletePath(path);
            written.remove(path);
          }, hasFile);
        }
        final store = DriftMatrixStore(db);
        if (identity && matrix) {
          await _validateMatrix(store, header, account);
          await store.clear();
          final client = store.openBox<String>('box_client');
          for (final e in (header['box_client'] as Map).entries) {
            await client.put(e.key, e.value);
          }
        }
        var count = 0;
        var devices = false;
        while (await _records.moveNext()) {
          final record = _records.current as Json;
          if (record.containsKey('history')) {
            final archive = decodeHistoryText(record['history']).archive;
            if (archive == null ||
                archive.appVersion != kMigrationAppVersion ||
                archive.manifest.accountJid != account.userId) {
              throw const FormatException();
            }
            final pending = Set<int>.from(record['media'] ?? const []);
            count += await restoreHistoryInto(
              db,
              archive,
              attachment: (i, existing) async =>
                  pending.remove(i) ? restoreFile(existing) : null,
            );
            if (pending.isNotEmpty) throw const FormatException();
          } else if (matrix && record.containsKey('matrix')) {
            count += await _mergeBoxes(
              store,
              record['matrix'] as Json,
              identity,
            );
          } else if (matrix && record.containsKey('file')) {
            final pair = record['file'] as List;
            final bucket = pair.first as String;
            if (!bucket.startsWith('media:!')) throw const FormatException();
            final box = store.openBox<String>(bucket);
            final restored = await restoreFile(await box.get(pair.last));
            if (restored != null) await box.put(pair.last, restored);
          } else if (!matrix &&
              identity &&
              !devices &&
              record.containsKey('devices')) {
            await _restoreDevices(db, account, record['devices'] as Json);
            devices = true;
          } else if (devices && record.containsKey('pins')) {
            for (final pin in record['pins'] as List) {
              await db.customStatement(
                'INSERT OR IGNORE INTO omemo2_pq_pins (bare_jid,classical_fingerprint,pq_ik) VALUES (?,?,?)',
                [pin[0], pin[1], base64Decode(pin[2])],
              );
            }
          } else {
            throw const FormatException();
          }
        }
        if (identity && !matrix && !devices) throw const FormatException();
        return count;
      });
    } catch (_) {
      await cache.deletePaths(written);
      rethrow;
    } finally {
      await close();
    }
  }
}

/// Validates the entire export before importing Matrix room keys.
///
/// The [keys] factory must return a fresh stream for each pass.
Future<int> importMegolm(mx.Client client, Stream<Json> Function() keys) async {
  final manager = client.encryption?.keyManager;
  if (manager == null || !client.isLogged()) throw const FormatException();
  await for (final key in keys()) {
    if (key['algorithm'] != 'm.megolm.v1.aes-sha2' ||
        !mx.RoomId(key['room_id']).isValid ||
        key['sender_key'] is! String ||
        vod.InboundGroupSession.import(key['session_key']).sessionId !=
            key['session_id']) {
      throw const FormatException();
    }
  }
  var count = 0;
  await for (final key in keys()) {
    final room = mx.RoomId(key['room_id']);
    final id = key['session_id'] as String;
    final previous = await manager.loadInboundGroupSession(room, id);
    await manager.setInboundGroupSession(
      room,
      id,
      key['sender_key'],
      key,
      forwarded: true,
      senderClaimedKeys: Map<String, String>.from(
        key['sender_claimed_keys'] ?? {},
      ),
    );
    if (!identical(previous, await manager.loadInboundGroupSession(room, id))) {
      count++;
    }
  }
  return count;
}
