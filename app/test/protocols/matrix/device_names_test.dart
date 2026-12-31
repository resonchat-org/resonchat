// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/client_identity.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/protocols/matrix/device_names.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';

class _Client extends Fake implements mx.Client {
  @override
  final mx.DeviceId deviceID = const mx.DeviceId('device');
  String name = 'ResonChat';
  bool fail = false;
  @override
  Future<mx.Device> getDevice(mx.DeviceId deviceId) async =>
      mx.Device(deviceId: deviceId, displayName: name);
  @override
  Future<void> updateDevice(mx.DeviceId deviceId, {String? displayName}) async {
    if (fail) throw StateError('offline');
    name = displayName!;
  }
}

void main() {
  late AccountDatabase db;
  setUp(() => db = AccountDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test(
    'automatic names keep their suffix, drop OS with app and retry failures',
    () async {
      final client = _Client();
      final names = MatrixDeviceNames(client, db);
      final suffix = await ClientIdentity.suffix(db);
      final identity = names.identity..shareApp = true;
      await names.sync();
      expect(client.name, 'ResonChat.$suffix');
      expect(identity.resource(suffix), client.name);
      identity.shareOs = true;
      await names.sync();
      expect(client.name, 'ResonChat.$suffix on ${identity.os}');
      identity.shareApp = false;
      expect(identity.os, isNull);
      expect(identity.resource(suffix), suffix);
      expect(identity.capsNode, startsWith('urn:uuid:'));
      client.fail = true;
      await expectLater(names.sync(), throwsStateError);
      client.fail = false;
      await MatrixDeviceNames(client, db).sync();
      expect(client.name, 'Device $suffix');
    },
  );

  test('remote and local custom names survive preference changes', () async {
    final client = _Client()..name = 'Desk';
    final names = MatrixDeviceNames(client, db);
    await names.sync();
    expect(client.name, 'Desk');
    await names.rename(client.deviceID, 'Travel');
    names.identity.shareApp = true;
    await names.sync();
    expect(client.name, 'Travel');
  });

  test(
    'new Matrix transactions and XMPP message IDs are independent UUIDs',
    () async {
      final matrix = MatrixClient(
        'private-account',
        DriftMatrixStore(db),
        mx.FakeMatrixApi(),
      );
      addTearDown(matrix.dispose);
      final xmpp = XmppService();
      final ids = {
        matrix.generateUniqueTransactionId(),
        matrix.generateUniqueTransactionId(),
        xmpp.allocateStanzaId(),
        xmpp.allocateStanzaId(),
      };
      expect(ids, hasLength(4));
      for (final id in ids) {
        expect(
          id,
          matches(
            RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
            ),
          ),
        );
      }
    },
  );
}
