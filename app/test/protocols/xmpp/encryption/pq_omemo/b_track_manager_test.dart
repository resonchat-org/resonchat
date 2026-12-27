// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID, PubSubManager;
import 'package:omemo_pq/omemo_pq.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/dual_track_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/b_track_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pin_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';

class _Pep extends Fake implements DualTrackManager {
  final bundles = <(String, int), Omemo2Bundle>{};
  var active = 0;
  var peak = 0;
  var fetched = 0;

  @override
  Future<({Set<int> devices, bool listReadable})> fetchPqDeviceIds(
    JID jid,
  ) async => (
    devices: {
      for (final (owner, id) in bundles.keys)
        if (owner == jid.toString()) id,
    },
    listReadable: true,
  );

  @override
  Future<Omemo2Bundle?> getPqBundle(JID jid, int deviceId) async {
    fetched++;
    active++;
    if (active > peak) peak = active;
    await Future<void>.value();
    active--;
    return bundles[(jid.toString(), deviceId)];
  }
}

class _Sender extends BTrackManager {
  _Sender(_Pep pep, AppOmemo2Store store)
    : super(
        tracks: () => pep,
        pubsubOf: PubSubManager.new,
        accountId: 'sender',
        store: store,
      );

  @override
  Future<bool> publish({bool force = false}) async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(OmemoPq.init);

  test('room bundles share a limit and each outgoing message commits all sessions once', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    List<int>? snapshot;
    var writes = 0;
    var failWrite = false;
    final store = AppOmemo2Store(
      sealed: Omemo2DeviceStore(
        accountId: 'sender',
        loadSecret: () async => snapshot,
        saveSecret: (bytes) async {
          writes++;
          if (failWrite) throw StateError('write failed');
          snapshot = bytes;
        },
        deleteSecret: () async => snapshot = null,
      ),
      pins: Omemo2PqPinDatabase(db),
      trust: FingerprintTrustStore(db),
    );
    const me = 'me@example.org';
    const room = 'room@conference.example.org';
    final pep = _Pep();
    final sender = _Sender(pep, store);
    sender.attachCapabilities(
      CapabilityService(tracks: () => pep, ourDeviceId: () async => null),
    );
    expect(await sender.initialise(me), isTrue);
    pep.bundles[(me, sender.deviceId!)] = (await sender.manager!
        .bundleToPublish(null))!;
    final members = <Omemo2Manager>[];
    for (var i = 0; i < kBundleFetchConcurrency + 1; i++) {
      final member = await Omemo2Manager.open(
        InMemoryOmemo2Store(),
        jid: 'user$i@example.org',
      );
      pep.bundles[(member.jid, member.deviceId)] = (await member
          .bundleToPublish(null))!;
      members.add(member);
    }
    Future<PqSendResult> send(String body) => sender.encrypt(
      recipients: [for (final m in members) m.jid, members.first.jid],
      to: room,
      body: body,
    );
    final first = await send('first');
    expect(first.message, isNotNull);
    expect(pep.peak, kBundleFetchConcurrency);
    final before = (await store.sealed.load())!.sessions;
    expect(before, hasLength(members.length));
    failWrite = true;
    await expectLater(send('failed'), throwsStateError);
    await expectLater(
      store.deleteSession(members.first.jid, members.first.deviceId),
      throwsStateError,
    );
    expect((await store.sealed.load())!.sessions, before);
    for (final (jid, rid) in before.keys) {
      expect(await store.loadSession(jid, rid), before[(jid, rid)]);
    }
    failWrite = false;
    writes = 0;
    final second = await send('second');
    expect(writes, 1);
    expect(pep.fetched, members.length);
    for (final member in members) {
      for (final (message, body) in [
        (first.message!, 'first'),
        (second.message!, 'second'),
      ]) {
        final result = await member.decryptMessage(
          Omemo2EncryptedMessage.fromXml(message.toXml())!,
          from: me,
          expectedTo: room,
        );
        expect(result.content?.body, body);
      }
    }
    final last = members.last;
    await store.setFingerprintStatus(
      last.jid,
      last.fingerprint,
      const Omemo2FingerprintStatus(Omemo2Trust.undecided, active: true),
    );
    final blocked = await send('unapproved');
    expect(blocked.blockedReason, PqBlockReason.undecidedDevice);
    expect(blocked.blockedJid, last.jid);
    expect(writes, 1);
    await store.setFingerprintStatus(
      last.jid,
      last.fingerprint,
      const Omemo2FingerprintStatus(Omemo2Trust.untrusted, active: true),
    );
    final partial = await send('incomplete');
    expect(partial.blockedReason, PqBlockReason.noTrustedDevice);
    expect(partial.blockedJid, last.jid);
    expect(writes, 1);
  });
}
