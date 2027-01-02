// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:libsignal_protocol_dart/libsignal_protocol_dart.dart'
    show SessionRecord;
import 'package:omemo_pq/omemo_pq.dart' show Omemo2Manager;

import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/migration/codec.dart';
import 'package:resonchat/migration/history_store.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

String? _text(Object? value) => value == null ? null : '$value';

int? _int(Object? value) => switch (value) {
  int v => v,
  num v => v.toInt(),
  String v => int.tryParse(v.trim()),
  _ => null,
};

bool _flag(Object? value) => switch (value) {
  bool v => v,
  num v => v != 0,
  String v => v.trim() == '1' || v.trim().toLowerCase() == 'true',
  _ => false,
};

Uint8List? _bytes(Object? value) {
  final raw = _text(value)?.replaceAll(RegExp(r'\s+'), '');
  if (raw == null || raw.isEmpty) return null;
  try {
    return Uint8List.fromList(base64Decode(base64.normalize(raw)));
  } on FormatException {
    return null;
  }
}

String _normalizeFingerprint(String fingerprint) =>
    fingerprint.replaceAll(RegExp(r'\s+'), '').toLowerCase();

String? _trust(Object? value) {
  final raw = _text(value)?.trim().toUpperCase();
  return switch (raw) {
    'TRUSTED' => 'blind',
    'VERIFIED' || 'VERIFIED_X509' => 'verified',
    'UNDECIDED' => 'undecided',
    'UNTRUSTED' || 'COMPROMISED' => 'untrusted',
    _ => null,
  };
}

({int id, int timestamp}) _signedPreKeyHeader(Uint8List bytes) {
  var position = 0;
  var id = 0;
  var timestamp = 0;
  int varint() {
    var result = 0;
    var shift = 0;
    while (position < bytes.length && shift < 64) {
      final byte = bytes[position++];
      result |= (byte & 0x7f) << shift;
      shift += 7;
      if (byte < 0x80) break;
    }
    return result;
  }

  while (position < bytes.length) {
    final tag = varint();
    final field = tag >> 3;
    final wire = tag & 7;
    if (wire == 0) {
      final value = varint();
      if (field == 1) id = value;
      if (field == 2) timestamp = value;
    } else if (wire == 1) {
      position += 8;
    } else if (wire == 2) {
      final length = varint();
      position += length;
    } else if (wire == 5) {
      position += 4;
    } else {
      break;
    }
    if (position > bytes.length) break;
  }
  return (id: id, timestamp: timestamp);
}

({int id, Uint8List record})? _latestSignedPreKey(Map<int, Uint8List> records) {
  ({int id, Uint8List record})? best;
  var bestTimestamp = -1;
  for (final entry in records.entries) {
    final header = _signedPreKeyHeader(entry.value);
    final id = header.id > 0 ? header.id : entry.key;
    if (best == null || header.timestamp >= bestTimestamp) {
      bestTimestamp = header.timestamp;
      best = (id: id, record: entry.value);
    }
  }
  return best;
}

/// Restores Conversations / monocles OMEMO and PQ OMEMO2 key material from
/// CEB rows. The CEB tables use the serialized records of the matching
/// libsignal generation, so they can be repacked into our sealed device
/// snapshots without exposing any plaintext key to disk.
Future<void> _restoreKeys(
  AccountDatabase db,
  StoredAccount account,
  Json data, {
  required List<Json> identities,
  required List<Json> pqIdentities,
  required Map<int, Uint8List> classicPreKeys,
  required Map<int, Uint8List> classicSignedPreKeys,
  required List<({String name, int deviceId, Uint8List record})>
  classicSessions,
  required Map<int, Uint8List> pqPreKeys,
  required Map<int, Uint8List> pqSignedPreKeys,
  required List<({String name, int deviceId, Uint8List record})> pqSessions,
  required Map<int, ({Uint8List record, bool lastResort})> kemPreKeys,
  required List<({int kemId, int spkId, Uint8List baseKey})> lastResortUses,
}) async {
  var accountKeys = <String, dynamic>{};
  final rawKeys = data['keys'];
  if (rawKeys is Map) {
    accountKeys = rawKeys.cast<String, dynamic>();
  } else if (rawKeys is String && rawKeys.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(rawKeys);
      if (decoded is Map) accountKeys = decoded.cast<String, dynamic>();
    } catch (_) {}
  }
  final deviceId = _int(accountKeys['axolotl_reg_id']);
  if (deviceId == null || deviceId <= 0) return;

  final own = account.userId.toLowerCase();
  final fingerprintDevices = <(String, String), int>{};
  for (final session in classicSessions) {
    try {
      final record = SessionRecord.fromSerialized(session.record);
      final remote = record.sessionState.getRemoteIdentityKey();
      if (remote == null) continue;
      final fp = remote
          .serialize()
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      fingerprintDevices[(
            session.name.toLowerCase(),
            _normalizeFingerprint(fp),
          )] =
          session.deviceId;
    } catch (_) {}
  }
  Json? ownClassic;
  Json? ownPqClassic;
  for (final row in identities) {
    final name = _text(row['name']);
    if (name == null || !_flag(row['ownkey'])) continue;
    final lower = name.toLowerCase();
    if (lower.endsWith('\u0000omemo2-own')) {
      ownPqClassic ??= row;
    } else if (lower == own) {
      ownClassic ??= row;
    }
  }

  if (ownClassic != null) {
    final raw = _bytes(ownClassic['key']);
    final signed = _latestSignedPreKey(classicSignedPreKeys);
    if (raw != null && raw.length >= 65 && signed != null) {
      final snapshot = <String, dynamic>{
        'jid': account.userId,
        'registrationId': deviceId,
        'identityPublicKey': base64Encode(raw.sublist(0, 33)),
        'identityPrivateKey': base64Encode(raw.sublist(raw.length - 32)),
        'signedPreKeyId': signed.id,
        'signedPreKeyRecord': base64Encode(signed.record),
        'preKeyRecords': {
          for (final entry in classicPreKeys.entries)
            '${entry.key}': base64Encode(entry.value),
        },
        'sessions': [
          for (final session in classicSessions)
            {
              'name': session.name,
              'deviceId': session.deviceId,
              'record': base64Encode(session.record),
            },
        ],
      };
      final store = OmemoDeviceStore.database(account.id, db);
      await store.restoreSnapshot(snapshot);
      await store.saveSnapshot(snapshot);
    }
  }

  final pqOwn = pqIdentities.where((row) {
    final name = _text(row['name']);
    return name != null &&
        (name.toLowerCase().endsWith('\u0000omemo2-pq-own') ||
            _text(row['fingerprint']) == 'self');
  }).firstOrNull;
  if (ownPqClassic != null && pqOwn != null) {
    final classicIdentity = _bytes(ownPqClassic['key']);
    final pqIdentity = _bytes(pqOwn['pq_key'] ?? pqOwn['key']);
    if (classicIdentity != null && pqIdentity != null) {
      final currentPreKey =
          _int(accountKeys['axolotl_cur_prekey_id']) ??
          pqPreKeys.keys.fold<int>(0, (a, b) => a > b ? a : b);
      final currentKemPreKey =
          _int(accountKeys['axolotl_cur_kem_prekey_id']) ??
          kemPreKeys.keys.fold<int>(0, (a, b) => a > b ? a : b);
      final device = <String, dynamic>{
        'v': 1,
        'jid': account.userId,
        'deviceId': deviceId,
        'identityKeyPair': base64Encode(classicIdentity),
        'pqIdentityKeyPair': base64Encode(pqIdentity),
        'signedPreKeys': {
          for (final entry in pqSignedPreKeys.entries)
            '${entry.key}': base64Encode(entry.value),
        },
        'preKeys': {
          for (final entry in pqPreKeys.entries)
            '${entry.key}': base64Encode(entry.value),
        },
        'kemPreKeys': {
          for (final entry in kemPreKeys.entries)
            '${entry.key}': {
              'record': base64Encode(entry.value.record),
              'lastResort': entry.value.lastResort,
            },
        },
        'currentPreKeyId': currentPreKey,
        'currentKemPreKeyId': currentKemPreKey,
        'publishedKemPreKeyIds': [
          for (final entry in kemPreKeys.entries)
            if (!entry.value.lastResort) entry.key,
        ],
        'lastResortUses': [
          for (final use in lastResortUses)
            {
              'kem': use.kemId,
              'spk': use.spkId,
              'base': base64Encode(use.baseKey),
            },
        ],
      };
      final snapshot = <String, dynamic>{
        'device': device,
        'sessions': [
          for (final session in pqSessions)
            {
              'jid': session.name,
              'rid': session.deviceId,
              'record': base64Encode(session.record),
            },
        ],
      };
      final store = Omemo2DeviceStore.database(account.id, db);
      store.restoreSnapshot(snapshot);
      await store.saveSnapshot(snapshot);
      try {
        final manager = await Omemo2Manager.open(
          AppOmemo2Store(
            sealed: store,
            pins: db.devicesDao,
            trust: FingerprintTrustStore(db),
          ),
          jid: account.userId,
          deviceId: deviceId,
        );
        for (final session in pqSessions) {
          final fp = await manager.sessionFingerprint(
            session.name,
            session.deviceId,
          );
          if (fp == null) continue;
          fingerprintDevices[(
                session.name.toLowerCase(),
                _normalizeFingerprint(fp),
              )] =
              session.deviceId;
        }
      } catch (_) {}
    }
  }

  final pinned = <(String, String)>{};
  for (final row in pqIdentities) {
    final name = _text(row['name']);
    final fingerprint = _text(row['fingerprint']);
    if (name == null || fingerprint == null || fingerprint == 'self') continue;
    if (name.toLowerCase().endsWith('\u0000omemo2-pq-own')) continue;
    pinned.add((name.toLowerCase(), _normalizeFingerprint(fingerprint)));
  }
  for (final row in identities) {
    final name = _text(row['name']);
    final fingerprint = _text(row['fingerprint']);
    if (name == null || fingerprint == null || fingerprint.trim().isEmpty) {
      continue;
    }
    final fp = _normalizeFingerprint(fingerprint);
    final ownRow = _flag(row['ownkey']);
    final lower = name.toLowerCase();
    final bool omemo2;
    final String bare;
    if (ownRow && lower.endsWith('\u0000omemo2-own')) {
      omemo2 = true;
      bare = own;
    } else if (ownRow && lower == own) {
      omemo2 = false;
      bare = own;
    } else if (ownRow) {
      omemo2 = lower.contains('omemo2');
      bare = own;
    } else {
      bare = lower;
      omemo2 = pinned.contains((bare, fp));
    }
    final trust = _trust(row['trust']) ?? 'undecided';
    final active = _flag(row['active']);
    final lastActivation = _int(row['last_activation']) ?? 0;
    final resolvedDevice = ownRow
        ? deviceId
        : (fingerprintDevices[(bare, fp)] ?? 0);
    await db
        .into(db.omemoIdentities)
        .insertOnConflictUpdate(
          OmemoIdentitiesCompanion.insert(
            bareJid: bare,
            fingerprint: fp,
            deviceId: resolvedDevice,
            omemo2: omemo2,
            trust: trust,
            active: active && (ownRow || resolvedDevice != 0),
            lastActivation: Value(lastActivation),
          ),
        );
  }
  for (final row in pqIdentities) {
    final name = _text(row['name']);
    final fingerprint = _text(row['fingerprint']);
    final rawKey = _bytes(row['pq_key'] ?? row['key']);
    if (name == null ||
        name.toLowerCase().endsWith('\u0000omemo2-pq-own') ||
        fingerprint == null ||
        fingerprint == 'self' ||
        rawKey == null) {
      continue;
    }
    await db.devicesDao.importPin(
      name.toLowerCase(),
      _normalizeFingerprint(fingerprint),
      rawKey,
    );
  }
}

/// Only consume account-scoped history and matching OMEMO key tables. Foreign
/// key stores and passwords never enter the target database. Paths are opaque
/// IDs, never opened.
Future<int> importCeb(
  AccountDatabase db,
  Json data,
  StoredAccount account,
  StreamIterator<Object> rows,
  Future<String> Function(Stream<Uint8List>) save,
  Future<void> Function(String) discard,
  bool Function(String?) hasFile,
) async {
  final chats = <String, String>{};
  final files = <String, String>{};
  final pending = <String, List<DownloadKey>>{};
  final used = <String>{};
  final identities = <Json>[];
  final pqIdentities = <Json>[];
  final classicPreKeys = <int, Uint8List>{};
  final classicSignedPreKeys = <int, Uint8List>{};
  final classicSessions = <({String name, int deviceId, Uint8List record})>[];
  final pqPreKeys = <int, Uint8List>{};
  final pqSignedPreKeys = <int, Uint8List>{};
  final pqSessions = <({String name, int deviceId, Uint8List record})>[];
  final kemPreKeys = <int, ({Uint8List record, bool lastResort})>{};
  final lastResortUses = <({int kemId, int spkId, Uint8List baseKey})>[];
  var count = 0;
  Future<void> message(Json v) async {
    final jid = chats[v['conversationUuid']];
    if (jid == null) throw const FormatException();
    final status = int.parse('${v['status']}');
    final incoming = status == MessageSendStatus.received;
    final stamp = int.parse('${v['timeSent']}') ~/ 1000;
    final id = (v['remoteMsgId'] ?? v['uuid']) as String;
    final roomId = v['serverMsgId'] as String? ?? '';
    final body = v['body'] as String? ?? '';
    final path = v['relativeFilePath'] as String?;
    final sender = incoming ? v['counterpart'] as String? ?? jid : 'me';
    final existing = await db.historyDao.matchImportedMessage(
      chat: jid,
      sender: sender,
      stanzaId: id,
      roomId: roomId,
      timestamp: DateTime.fromMillisecondsSinceEpoch(stamp * 1000),
      body: body,
    );
    if (hasFile(
      existing == null
          ? null
          : await db.downloadsDao.path(existing.downloadKey),
    )) {
      return;
    }
    var local = '';
    if (path != null && files.containsKey(path)) {
      local = files[path]!;
      used.add(path);
    }
    if (existing != null) {
      if (local.isNotEmpty) {
        await db.downloadsDao.put(existing.downloadKey, local);
      } else if (path != null) {
        (pending[path] ??= []).add(existing.downloadKey);
      }
      return;
    }
    final rowId = await db.historyDao.importMessage(
      jid: jid,
      id: id,
      sender: sender,
      stamp: stamp,
      roomId: roomId,
      body: body,
      incoming: incoming,
      status: importedSendStatus(status),
      encryption: switch ('${v['encryption']}') {
        '5' => Track.omemo.stored,
        '8' => Track.pqOmemo.stored,
        _ => Track.none.stored,
      },
      path: local,
      name: path?.split('/').last ?? '',
      url: path != null && body.startsWith('https://')
          ? body.split('|').first
          : '',
    );
    if (path != null && local.isEmpty) {
      (pending[path] ??= []).add(xmppDownloadKey(jid, rowId));
    }
    count++;
  }

  var more = await rows.moveNext();
  while (more) {
    final row = rows.current as Json;
    final v = row['values'] as Json;
    final table = row['table'];
    if (table == 'conversations') {
      if (v['accountUuid'] != data['uuid']) throw const FormatException();
      final jid = (v['contactJid'] as String).split('/').first;
      if (jid.isEmpty || chats.containsKey(v['uuid'])) {
        throw const FormatException();
      }
      chats[v['uuid'] as String] = jid;
      await db.historyDao.importConversation(
        jid,
        v['name'] ?? jid,
        '${v['mode']}' == '1',
        (int.tryParse('${v['created']}') ?? 0) ~/ 1000,
      );
    } else if (table == 'files') {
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
        for (final key in pending.remove(path) ?? const <DownloadKey>[]) {
          await db.downloadsDao.put(key, local);
          used.add(path);
        }
      }
      continue;
    } else if (table == 'messages') {
      await message(v);
    } else if (table == 'identities') {
      identities.add(v);
    } else if (table == 'omemo2_pq_identities') {
      pqIdentities.add(v);
    } else if (table == 'prekeys' || table == 'signed_prekeys') {
      final id = _int(v['id']);
      final key = _bytes(v['key']);
      if (id != null && key != null) {
        (table == 'prekeys' ? classicPreKeys : classicSignedPreKeys)[id] = key;
      }
    } else if (table == 'sessions') {
      final name = _text(v['name']);
      final id = _int(v['device_id']);
      final key = _bytes(v['key']);
      if (name != null && id != null && key != null) {
        classicSessions.add((name: name, deviceId: id, record: key));
      }
    } else if (table == 'omemo2_prekeys' || table == 'omemo2_signed_prekeys') {
      final id = _int(v['id']);
      final key = _bytes(v['key']);
      if (id != null && key != null) {
        (table == 'omemo2_prekeys' ? pqPreKeys : pqSignedPreKeys)[id] = key;
      }
    } else if (table == 'omemo2_sessions') {
      final name = _text(v['name']);
      final id = _int(v['device_id']);
      final key = _bytes(v['key']);
      if (name != null && id != null && key != null) {
        pqSessions.add((name: name, deviceId: id, record: key));
      }
    } else if (table == 'kyber_prekeys') {
      final id = _int(v['id']);
      final key = _bytes(v['key']);
      if (id != null && key != null) {
        kemPreKeys[id] = (record: key, lastResort: _flag(v['is_last_resort']));
      }
    } else if (table == 'kyber_last_resort_sessions') {
      final kemId = _int(v['kem_prekey_id']);
      final spkId = _int(v['signed_prekey_id'] ?? v['spk_id']);
      final baseKey = _bytes(v['base_key']);
      if (kemId != null && spkId != null && baseKey != null) {
        lastResortUses.add((kemId: kemId, spkId: spkId, baseKey: baseKey));
      }
    }
    more = await rows.moveNext();
  }
  for (final e in files.entries) {
    if (!used.contains(e.key)) await discard(e.value);
  }
  await _restoreKeys(
    db,
    account,
    data,
    identities: identities,
    pqIdentities: pqIdentities,
    classicPreKeys: classicPreKeys,
    classicSignedPreKeys: classicSignedPreKeys,
    classicSessions: classicSessions,
    pqPreKeys: pqPreKeys,
    pqSignedPreKeys: pqSignedPreKeys,
    pqSessions: pqSessions,
    kemPreKeys: kemPreKeys,
    lastResortUses: lastResortUses,
  );
  return count;
}
