// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Variable;

import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/persistence/database.dart';

/// Only consume account-scoped history. Foreign key stores and passwords
/// never enter the target database. Paths are opaque IDs, never opened.
Future<int> importCeb(
  AppDatabase db,
  Json data,
  StreamIterator<Object> rows,
  Future<String> Function(Stream<Uint8List>) save,
  Future<void> Function(String) discard,
) async {
  final chats = <String, String>{};
  final files = <String, String>{};
  final pending = <String, List<int>>{};
  final used = <String>{};
  var count = 0;
  Future<void> message(Json v) async {
    final jid = chats[v['conversationUuid']];
    if (jid == null) throw const FormatException();
    final status = int.parse('${v['status']}');
    final incoming = status == 0;
    final stamp = int.parse('${v['timeSent']}') ~/ 1000;
    final id = v['remoteMsgId'] ?? v['uuid'] as String;
    final body = v['body'] ?? '';
    final path = v['relativeFilePath'] as String?;
    final sender = incoming ? v['counterpart'] ?? jid : 'me';
    final values = [jid, id, sender, stamp];
    final existing = await db
        .customSelect(
          'SELECT id,local_path FROM messages WHERE chat_jid=? AND stanza_id=? AND sender=? AND timestamp=? LIMIT 1',
          variables: [
            Variable(jid),
            Variable(id as String),
            Variable(sender as String),
            Variable(stamp),
          ],
        )
        .getSingleOrNull();
    if (existing != null && existing.read<String>('local_path').isNotEmpty) {
      return;
    }
    var local = '';
    if (path != null && files.containsKey(path)) {
      local = files[path]!;
      used.add(path);
    }
    if (path != null && local.isEmpty && existing != null) {
      (pending[path] ??= []).add(existing.read<int>('id'));
    }
    if (existing != null) {
      if (local.isNotEmpty) {
        await db.customStatement(
          'UPDATE messages SET local_path=? WHERE id=?',
          [local, existing.read<int>('id')],
        );
      }
      return;
    }
    await db.customStatement(
      'INSERT INTO messages (chat_jid,stanza_id,sender,timestamp,room_stanza_id,body,incoming,send_status,enc_mode,local_path,media_name,media_url) '
      'VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
      [
        ...values,
        v['serverMsgId'] ?? '',
        body,
        incoming ? 1 : 0,
        const [1, 5].contains(status) ? 3 : status,
        switch ('${v['encryption']}') {
          '5' => 'OM',
          '8' => 'O2',
          _ => 'NO',
        },
        local,
        path?.split('/').last ?? '',
        path != null && body is String && body.startsWith('https://')
            ? body.split('|').first
            : '',
      ],
    );
    await db.customStatement(
      'UPDATE chats SET last_activity=max(last_activity,?) WHERE jid=?',
      [stamp, jid],
    );
    if (path != null && local.isEmpty) {
      final id = await db
          .customSelect('SELECT last_insert_rowid() AS id')
          .getSingle();
      (pending[path] ??= []).add(id.read<int>('id'));
    }
    count++;
  }

  var more = await rows.moveNext();
  while (more) {
    final row = rows.current as Json;
    final v = row['values'] as Json;
    if (row['table'] == 'conversations') {
      if (v['accountUuid'] != data['uuid']) throw const FormatException();
      final jid = (v['contactJid'] as String).split('/').first;
      if (jid.isEmpty || chats.containsKey(v['uuid'])) {
        throw const FormatException();
      }
      chats[v['uuid'] as String] = jid;
      await db.customStatement(
        'INSERT OR IGNORE INTO chats (jid,title,is_group,last_activity) VALUES (?,?,?,?)',
        [
          jid,
          v['name'] ?? jid,
          '${v['mode']}' == '1' ? 1 : 0,
          (int.tryParse('${v['created']}') ?? 0) ~/ 1000,
        ],
      );
    } else if (row['table'] == 'files') {
      final path = v['path'] as String;
      if (files.containsKey(path)) throw const FormatException();
      var truncated = false;
      Stream<Uint8List> chunks() async* {
        var sequence = 0;
        while (more) {
          final part = rows.current as Json;
          if (part['table'] != 'files' || part['values']['path'] != path) break;
          final values = part['values'] as Json;
          if (values['truncated'] == true) {
            truncated = true;
            more = await rows.moveNext();
            return;
          }
          if (int.parse('${values['sequence']}') != sequence++) {
            throw const FormatException();
          }
          yield base64Decode(values['content'] as String);
          more = await rows.moveNext();
        }
      }

      final local = await save(chunks());
      if (truncated) {
        await discard(local);
      } else {
        files[path] = local;
        for (final id in pending.remove(path) ?? const <int>[]) {
          await db.customStatement(
            'UPDATE messages SET local_path=? WHERE id=?',
            [local, id],
          );
          used.add(path);
        }
      }
      continue;
    } else if (row['table'] == 'messages') {
      await message(v);
    }
    more = await rows.moveNext();
  }
  for (final e in files.entries) {
    if (!used.contains(e.key)) await discard(e.value);
  }
  return count;
}
