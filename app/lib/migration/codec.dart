// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'package:archive/archive.dart' show GZipEncoder, GZipDecoder;
import 'package:cryptography/cryptography.dart';
import 'package:pointycastle/export.dart' as pc;

import 'package:resonchat/migration/json_stream.dart';
import 'package:resonchat/persistence/encrypted_stream.dart';
import 'package:resonchat/platform/migration_file_io.dart'
    if (dart.library.js_interop) 'package:resonchat/platform/migration_file_web.dart';

typedef Json = Map<String, dynamic>;

const _magic = 'ResonChat\x02';
const _megolm = '-----BEGIN MEGOLM SESSION DATA-----';
const _end = '-----END MEGOLM SESSION DATA-----';

enum MigrationFormat {
  native,
  ceb,
  fluffy,
  megolm;

  bool get requiresPassword => this != MigrationFormat.fluffy;

  /// Megolm key exports contain room keys only.
  bool get hasAccountIdentity => this != MigrationFormat.megolm;
}

/// Read enough for the longest signature, then replay it to the decoder.
Future<({MigrationFormat format, Stream<Uint8List> bytes})> readMigrationSource(
  ByteReader reader,
) async {
  final prefix = await reader.read(_megolm.length);
  Stream<Uint8List> bytes() async* {
    yield prefix;
    yield* reader.remaining();
  }

  return (format: _detectFormat(prefix), bytes: bytes());
}

MigrationFormat _detectFormat(Uint8List data) {
  if (data.isEmpty) {
    throw const FormatException();
  }
  final prefix = latin1.decode(data);
  if (prefix.startsWith(_magic)) return MigrationFormat.native;
  if (prefix.startsWith(_megolm)) return MigrationFormat.megolm;
  if (prefix.trimLeft().startsWith('{')) return MigrationFormat.fluffy;
  if (data.length >= 4 &&
      const [2, 3, 4, 5].contains(ByteData.sublistView(data).getUint32(0))) {
    return MigrationFormat.ceb;
  }
  throw const FormatException();
}

SecretKey _argon(String password, Uint8List salt) {
  if (password.isEmpty) throw const FormatException();
  final generator = pc.Argon2BytesGenerator()
    ..init(
      pc.Argon2Parameters(
        pc.Argon2Parameters.ARGON2_id,
        salt,
        desiredKeyLength: 32,
        iterations: 3,
        memory: 65536,
        lanes: 4,
        version: 0x13,
      ),
    );
  return SecretKey(generator.process(utf8.encode(password)));
}

// A file contains a salt, authenticated blocks and a mandatory authenticated
// end marker. JSON pages are compressed in bounded slices. Binary attachments
// are already commonly compressed, so store their bytes directly.
const _sliceSize = streamBlockSize - 1024;

enum _Kind { jsonPart, jsonEnd, binary }

Future<SecretKey> _derive((String, Uint8List) args) =>
    compute(_deriveSync, args);
SecretKey _deriveSync((String, Uint8List) args) => _argon(args.$1, args.$2);

Stream<Uint8List> _pack(Stream<Object> records) async* {
  await for (final record in records) {
    if (record is Uint8List) {
      if (record.isEmpty || record.length > _sliceSize) {
        throw const FormatException();
      }
      yield (BytesBuilder(copy: false)
            ..addByte(_Kind.binary.index)
            ..add(record))
          .takeBytes();
      continue;
    }
    final raw = utf8.encode(jsonEncode(record as Json));
    for (var i = 0; i < raw.length; i += _sliceSize) {
      final last = i + _sliceSize >= raw.length;
      final part = Uint8List.sublistView(
        raw,
        i,
        last ? raw.length : i + _sliceSize,
      );
      final zipped = const GZipEncoder().encodeBytes(part);
      yield (BytesBuilder(copy: false)
            ..addByte((last ? _Kind.jsonEnd : _Kind.jsonPart).index)
            ..add(zipped))
          .takeBytes();
    }
  }
}

Stream<Uint8List> attachmentBlocks(Stream<Uint8List> source) =>
    splitBlocks(source, size: _sliceSize);

Stream<Uint8List> encryptMigration(
  Stream<Object> records,
  String password,
) async* {
  final salt = Uint8List.fromList(SecretKeyData.random(length: 16).bytes);
  final header = Uint8List.fromList([...ascii.encode(_magic), ...salt]);
  final key = await _derive((password, salt));
  yield header;
  yield* sealBlocks(_pack(records), key, header);
}

Stream<Object> openMigration(Stream<Uint8List> source, String password) async* {
  final reader = ByteReader(source);
  try {
    final header = await reader.read(_magic.length + 16);
    if (_detectFormat(header) != MigrationFormat.native) {
      throw const FormatException();
    }
    final key = await _derive((password, header.sublist(_magic.length)));
    final parts = BytesBuilder(copy: false);
    await for (final block in openBlocks(reader, key, header)) {
      if (block.first == _Kind.binary.index) {
        if (parts.isNotEmpty) throw const FormatException();
        yield Uint8List.sublistView(block, 1);
        continue;
      }
      if (block.first > _Kind.jsonEnd.index) throw const FormatException();
      parts.add(
        const GZipDecoder().decodeBytes(
          Uint8List.sublistView(block, 1),
          verify: true,
          throwOnError: true,
          maxOutputSize: _sliceSize,
        ),
      );
      if (block.first == _Kind.jsonEnd.index) {
        yield jsonDecode(utf8.decode(parts.takeBytes())) as Json;
      }
    }
    if (parts.isNotEmpty) throw const FormatException();
  } finally {
    await reader.cancel();
  }
}

// Java DataOutputStream.writeUTF stores UTF-16 code units as modified UTF-8.
String _modifiedUtf(Uint8List bytes) {
  final units = <int>[];
  for (var i = 0; i < bytes.length;) {
    final a = bytes[i++];
    int continuation() {
      final b = bytes[i++];
      if (b & 192 != 128) throw const FormatException();
      return b & 63;
    }

    if (a < 128) {
      units.add(a);
    } else if (a & 224 == 192) {
      units.add((a & 31) << 6 | continuation());
    } else if (a & 240 == 224) {
      units.add((a & 15) << 12 | continuation() << 6 | continuation());
    } else {
      throw const FormatException();
    }
  }
  return String.fromCharCodes(units);
}

/// Protect temporary copies of unencrypted exports, including Matrix session data.
Future<({Stream<Uint8List> Function() read, Future<void> Function() delete})>
stageEncryptedMigration(Stream<Uint8List> plain) async {
  final key = SecretKeyData.random(length: 32);
  final file = await stageMigration(
    sealBlocks(splitBlocks(plain), key, const []),
  );
  Stream<Uint8List> open() async* {
    final reader = ByteReader(file.read());
    try {
      yield* openBlocks(reader, key, const []);
    } finally {
      await reader.cancel();
    }
  }

  return (read: open, delete: file.delete);
}

// Single-tag imports cannot be parsed until the entire ciphertext has been
// authenticated. Stage encrypted chunks with an ephemeral key, never plaintext.
class StagedRows {
  StagedRows._(this.read, this.close);
  final Stream<Json> Function() read;
  final Future<void> Function() close;

  static Future<StagedRows> _stage(
    Stream<Uint8List> plain, {
    bool gzip = false,
  }) async {
    final file = await stageEncryptedMigration(plain);
    return StagedRows._(
      () => JsonStream(
        gzip
            ? inflateMigration(splitBlocks(file.read(), size: 4096))
            : file.read(),
      ).array(),
      file.delete,
    );
  }

  static Future<StagedRows> megolm(Stream<Uint8List> input, String password) =>
      _stage(_keys(input, password));
}

Stream<Json> cebRows(Stream<Uint8List> source, String password) async* {
  final reader = ByteReader(source);
  try {
    final version = ByteData.sublistView(await reader.read(4)).getUint32(0);
    if (version < 2 || version > 5) throw const FormatException();
    Future<String> text() async => _modifiedUtf(
      await reader.read(
        ByteData.sublistView(await reader.read(2)).getUint16(0),
      ),
    );
    await text();
    final jid = (await text()).trim().toLowerCase();
    await reader.read(8);
    final nonce = await reader.read(12);
    final salt = await reader.read(16);
    late SecretKey key;
    if (version == 5) {
      if ((await reader.read(1)).single != 1) throw const FormatException();
      final hex = password.replaceAll(RegExp(r'[\s-]'), '');
      if (!RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hex)) {
        throw const FormatException();
      }
      key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey([
          for (var i = 0; i < 64; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ]),
        nonce: salt,
        info: utf8.encode('monocles-backup-v5\x00$jid'),
      );
    } else if (version == 4) {
      key = await _derive((password, salt));
    } else {
      key = await Pbkdf2(
        macAlgorithm: Hmac.sha1(),
        iterations: 1024,
        bits: 128,
      ).deriveKeyFromPassword(password: password, nonce: salt);
    }

    final staged = await StagedRows._stage(
      decryptGcmStream(reader.remaining(), key, nonce, Uint8List(0)),
      gzip: true,
    );
    try {
      var first = true;
      await for (final row in staged.read()) {
        if (first) {
          final account = row['values'] as Json;
          final accountJid = '${account['username']}@${account['server']}'
              .trim()
              .toLowerCase();
          if (row['table'] != 'accounts' || accountJid != jid) {
            throw const FormatException();
          }
          first = false;
          yield {
            'user': jid,
            'protocol': 'xmpp',
            'uuid': account['uuid'] as String,
            'keys': account['keys'],
          };
        } else if (row['table'] == 'accounts') {
          throw const FormatException();
        } else if (const [
          'conversations',
          'messages',
          'files',
          'identities',
          'omemo2_pq_identities',
          'prekeys',
          'signed_prekeys',
          'sessions',
          'omemo2_prekeys',
          'omemo2_signed_prekeys',
          'omemo2_sessions',
          'kyber_prekeys',
          'kyber_last_resort_sessions',
        ].contains(row['table'])) {
          yield row;
        }
      }
      if (first) throw const FormatException();
    } finally {
      await staged.close();
    }
  } finally {
    await reader.cancel();
  }
}

Stream<Uint8List> _armor(Stream<Uint8List> source) async* {
  final reader = ByteReader(source);
  try {
    if (ascii.decode(await reader.read(_megolm.length)) != _megolm) {
      throw const FormatException();
    }
    final end = _end.replaceAll(' ', '');
    var pending = '';
    await for (final chunk in reader.remaining()) {
      pending += ascii.decode(chunk).replaceAll(RegExp(r'\s'), '');
      final n = (pending.length - end.length) ~/ 4 * 4;
      if (n > 0) {
        yield base64Decode(pending.substring(0, n));
        pending = pending.substring(n);
      }
    }
    if (!pending.endsWith(end)) throw const FormatException();
    yield base64Decode(
      base64.normalize(pending.substring(0, pending.length - end.length)),
    );
  } finally {
    await reader.cancel();
  }
}

Stream<Uint8List> _keys(Stream<Uint8List> source, String password) async* {
  final reader = ByteReader(_armor(source));
  try {
    final bytes = await reader.read(37);
    if (bytes.first != 1) throw const FormatException();
    final rounds = ByteData.sublistView(bytes).getUint32(33);
    if (rounds < 1 || rounds > 10000000) throw const FormatException();
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha512(),
      iterations: rounds,
      bits: 512,
    ).deriveKeyFromPassword(password: password, nonce: bytes.sublist(1, 17));
    final material = await key.extractBytes();

    final mac = pc.HMac(pc.SHA256Digest(), 64)
      ..init(pc.KeyParameter(Uint8List.fromList(material.sublist(32))))
      ..update(bytes, 0, 37);
    final cipher = pc.SICStreamCipher(pc.AESEngine())
      ..init(
        false,
        pc.ParametersWithIV(
          pc.KeyParameter(Uint8List.fromList(material.sublist(0, 32))),
          bytes.sublist(17, 33),
        ),
      );
    var tail = Uint8List(0);
    await for (final part in reader.remaining()) {
      final data =
          (BytesBuilder(copy: false)
                ..add(tail)
                ..add(part))
              .takeBytes();
      if (data.length <= 32) {
        tail = data;
        continue;
      }
      final n = data.length - 32;
      tail = data.sublist(n);
      mac.update(data, 0, n);
      final out = Uint8List(n);
      cipher.processBytes(data, 0, n, out, 0);
      yield out;
    }
    final expected = Uint8List(32);
    mac.doFinal(expected, 0);
    if (Mac(expected) != Mac(tail)) throw const FormatException();
  } finally {
    await reader.cancel();
  }
}
