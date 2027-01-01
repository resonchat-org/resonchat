// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:test/test.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/connection/stream_management_store.dart';

class _Attributes implements XmppManagerAttributes {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AccountDatabase db;
  setUp(() => db = AccountDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test(
    'changing the requested resource prevents resuming a branded login',
    () async {
      await DriftStreamManagementManager(
        db,
        requestedResource: 'ResonChat.abc',
      ).setState(
        const StreamManagementState(
          1,
          2,
          resource: 'server-assigned',
          streamResumptionId: 'old',
        ),
      );
      final next = DriftStreamManagementManager(db, requestedResource: 'abc');
      await next.loadState();
      expect(next.state.streamResumptionId, isNull);
      final unchanged = DriftStreamManagementManager(
        db,
        requestedResource: 'ResonChat.abc',
      );
      await unchanged.loadState();
      expect(unchanged.state.streamResumptionId, 'old');
    },
  );

  test(
    'a fresh manager resumes both counters and clears the stored session',
    () async {
      await DriftStreamManagementManager(db).setState(
        const StreamManagementState(
          3,
          7,
          resource: 'phone',
          streamResumptionId: 'abc',
          streamResumptionLocation: 'xmpp.example',
        ),
      );
      final manager = DriftStreamManagementManager(db)..register(_Attributes());
      await manager.loadState();
      final state = manager.state;
      expect((state.c2s, state.s2c), (3, 7));
      expect(state.resource, 'phone');
      expect(state.streamResumptionId, 'abc');
      expect(state.streamResumptionLocation, 'xmpp.example');
      await manager.resetState();
      expect(manager.state.streamResumptionId, isNull);
      expect(await db.metadataDao.metaValue(smStateMetaKey), isNull);
    },
  );

  test('retry backoff retains SM state until explicit logout', () async {
    final service = XmppService(accountDb: db);
    await DriftStreamManagementManager(db).setState(
      const StreamManagementState(
        3,
        7,
        resource: 'phone',
        streamResumptionId: 'abc',
      ),
    );
    await service.suspendForReconnect();
    final restored = DriftStreamManagementManager(db);
    await restored.loadState();
    expect(restored.state.streamResumptionId, 'abc');
    expect(restored.state.s2c, 7);
    await service.disconnect();
    expect(await db.metadataDao.metaValue(smStateMetaKey), isNull);
  });

  test(
    'a corrupt counter cannot partially restore the resumption id',
    () async {
      for (final raw in [
        '{"c2s":3,"s2c":7,"streamResumptionId":"abc"}',
        for (final n in ['"bad"', '-1', '4294967296', '3.5', 'null'])
          '{"c2s":$n,"s2c":7,"streamResumptionId":"abc","resource":"phone"}',
      ]) {
        await db.metadataDao.setMetaValue(smStateMetaKey, raw);
        final manager = DriftStreamManagementManager(db)
          ..register(_Attributes());
        await manager.loadState();
        expect(manager.state.streamResumptionId, isNull, reason: raw);
      }
    },
  );
}
