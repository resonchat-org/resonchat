// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:pointycastle/export.dart' as pc;

import 'package:resonchat/persistence/legacy_gcm.dart';

const streamBlockSize = 256 * 1024;

/// Reads across arbitrary transport boundaries without collecting the source.
class ByteReader {
  ByteReader(Stream<Uint8List> source) : _iterator = StreamIterator(source);
  final StreamIterator<Uint8List> _iterator;
  Uint8List _pending = Uint8List(0);
  Future<bool> get hasBytes async {
    while (_pending.isEmpty) {
      if (!await _iterator.moveNext()) return false;
      _pending = _iterator.current;
    }
    return true;
  }

  Future<Uint8List> read(int size) async {
    final result = Uint8List(size);
    var offset = 0;
    while (offset < size) {
      if (!await hasBytes) {
        throw const FormatException('Unexpected end of file');
      }
      final n = _pending.length < size - offset
          ? _pending.length
          : size - offset;
      result.setRange(offset, offset + n, _pending);
      _pending = Uint8List.sublistView(_pending, n);
      offset += n;
    }
    return result;
  }

  Stream<Uint8List> remaining() async* {
    while (await hasBytes) {
      final bytes = _pending;
      _pending = Uint8List(0);
      yield bytes;
    }
  }

  Future<void> cancel() => _iterator.cancel();
}

/// Each file must have a fresh key. The block position determines the nonce.
/// A separate authenticated empty block commits the exact end of the stream.
Uint8List _nonce(int index) {
  final data = ByteData(12);
  data.setUint32(4, index ~/ 0x100000000);
  data.setUint32(8, index % 0x100000000);
  return data.buffer.asUint8List();
}

Stream<Uint8List> sealBlocks(
  Stream<Uint8List> source,
  SecretKey key,
  List<int> header,
) async* {
  final cipher = AesGcm.with256bits();
  var index = 0;
  Future<Uint8List> seal(Uint8List bytes) async {
    final size = (ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List();
    final box = await cipher.encrypt(
      bytes,
      secretKey: key,
      nonce: _nonce(index++),
      aad: [...header, ...size],
    );
    return (BytesBuilder(copy: false)
          ..add(size)
          ..add(box.cipherText)
          ..add(box.mac.bytes))
        .takeBytes();
  }

  await for (final block in source) {
    if (block.isEmpty || block.length > streamBlockSize) {
      throw ArgumentError('Invalid block length');
    }
    yield await seal(block);
  }
  yield await seal(Uint8List(0));
}

Stream<Uint8List> openBlocks(
  ByteReader reader,
  SecretKey key,
  List<int> header,
) async* {
  final cipher = AesGcm.with256bits();
  for (var index = 0; ; index++) {
    final size = await reader.read(4);
    final length = ByteData.sublistView(size).getUint32(0);
    if (length > streamBlockSize) {
      throw const FormatException('Invalid block length');
    }
    final body = await reader.read(length);
    final tag = await reader.read(16);
    final bytes = await cipher.decrypt(
      SecretBox(body, nonce: _nonce(index), mac: Mac(tag)),
      secretKey: key,
      aad: [...header, ...size],
    );
    if (length == 0) {
      if (await reader.hasBytes) throw const FormatException('Trailing bytes');
      return;
    }
    yield bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  }
}

Stream<Uint8List> splitBlocks(
  Stream<Uint8List> source, {
  int size = streamBlockSize,
}) async* {
  await for (final bytes in source) {
    for (var i = 0; i < bytes.length; i += size) {
      yield Uint8List.sublistView(
        bytes,
        i,
        i + size > bytes.length ? bytes.length : i + size,
      );
    }
  }
}

/// Single-tag legacy streams must be consumed to EOF before committing output.
Stream<Uint8List> decryptGcmStream(
  Stream<Uint8List> input,
  SecretKey key,
  Uint8List nonce,
  Uint8List aad,
) async* {
  final cipher = LegacyGcm(pc.AESEngine())
    ..init(
      false,
      pc.AEADParameters(
        pc.KeyParameter(Uint8List.fromList(await key.extractBytes())),
        128,
        nonce,
        aad,
      ),
    );
  // Feed the single-tag decoder aligned, full buffers except at EOF.
  final pending = Uint8List(streamBlockSize);
  var used = 0;
  Stream<Uint8List> aligned() async* {
    await for (final chunk in input) {
      var offset = 0;
      while (offset < chunk.length) {
        final n = chunk.length - offset < streamBlockSize - used
            ? chunk.length - offset
            : streamBlockSize - used;
        pending.setRange(used, used + n, chunk, offset);
        used += n;
        offset += n;
        if (used == streamBlockSize) {
          yield pending;
          used = 0;
        }
      }
    }
    if (used > 0) yield Uint8List.sublistView(pending, 0, used);
  }

  await for (final bytes in aligned()) {
    final out = Uint8List(bytes.length + 32);
    final n = cipher.processBytes(bytes, 0, bytes.length, out, 0);
    if (n > 0) yield Uint8List.sublistView(out, 0, n);
  }
  final last = Uint8List(32);
  final n = cipher.doFinal(last, 0);
  if (n > 0) yield Uint8List.sublistView(last, 0, n);
}
