// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption/encryption.dart';
import 'package:matrix/encryption/key_manager.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/encryption/megolm.dart';

class _Keys extends Fake implements KeyManager {
  int calls = 0;
  Completer<void>? pending;
  @override
  Future<void> prepareOutboundGroupSession(mx.RoomId roomId) async {
    calls++;
    await pending?.future;
  }
}

class _Encryption extends Fake implements Encryption {
  @override
  final _Keys keyManager = _Keys();
}

class _Client extends Fake implements mx.Client {
  @override
  final _Encryption encryption = _Encryption();
  @override
  bool encryptionEnabled = true;
  @override
  mx.UserId get userID => const mx.UserId('@me:example.org');
  @override
  final userDeviceKeys = <String, mx.DeviceKeysList>{};
}

class _Room extends Fake implements mx.Room {
  @override
  final _Client client = _Client();
  @override
  mx.RoomId get id => const mx.RoomId('!room:example.org');
  @override
  bool encrypted = true;
  @override
  mx.UserId? directChatMatrixID;
}

class _Device extends Fake implements mx.DeviceKeys {
  @override
  bool get isValid => true;
  @override
  bool encryptToDevice = false;
}

void main() {
  test(
    'concurrent sends share only in-flight preparation and can retry failures',
    () async {
      final room = _Room();
      final keys = room.client.encryption.keyManager;
      final pending = keys.pending = Completer<void>();
      final first = prepareMatrixSend(room);
      final second = prepareMatrixSend(room);
      expect(keys.calls, 1);
      pending.completeError(StateError('disconnected'));
      await expectLater(Future.wait([first, second]), throwsStateError);
      keys.pending = null;
      await prepareMatrixSend(room);
      expect(keys.calls, 2);
    },
  );

  test(
    'plaintext skips preparation and encrypted rooms require the SDK',
    () async {
      final room = _Room()..encrypted = false;
      room.client.encryptionEnabled = false;
      await prepareMatrixSend(room);
      room.encrypted = true;
      await expectLater(prepareMatrixSend(room), throwsStateError);
      expect(room.client.encryption.keyManager.calls, 0);
    },
  );
  test('only a DM with no SDK-eligible device pauses delivery', () async {
    final room = _Room();
    const peer = mx.UserId('@alice:example.org');
    final device = _Device();
    room.client.userDeviceKeys[peer] = mx.DeviceKeysList(
      peer,
      room.client,
      outdated: false,
      deviceKeys: {'phone': device},
    );
    await prepareMatrixSend(room);
    room.directChatMatrixID = peer;
    await expectLater(
      prepareMatrixSend(room),
      throwsA(isA<MatrixNoEligibleDevice>()),
    );
    device.encryptToDevice = true;
    await prepareMatrixSend(room);
    expect(room.client.encryption.keyManager.calls, 3);
  });
}
