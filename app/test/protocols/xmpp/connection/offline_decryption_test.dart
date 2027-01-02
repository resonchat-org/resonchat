// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_dart/omemo_dart.dart' as classic;
import 'package:omemo_pq/omemo_pq.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';

class _PendingPep extends Fake implements OmemoPubSub {
  final started = Completer<void>();
  final finish = Completer<void>();
  final lookups = <(String, int)>[];

  @override
  final failures = KeyFailures();

  @override
  Future<Omemo2Bundle?> getPqBundle(JID jid, int deviceId) async {
    lookups.add((jid.toString(), deviceId));
    return null;
  }

  @override
  Future<({Omemo2Bundle? bundle, bool reachable})> fetchPqBundle(
    JID jid,
    int deviceId,
  ) async {
    started.complete();
    await finish.future;
    return (bundle: null, reachable: false);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(OmemoPq.init);
  const sender = 'alice@example.org';
  const me = 'bob@example.org';
  late AccountDatabase db;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AccountDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  AppOmemo2Store openStore() => AppOmemo2Store(
    sealed: Omemo2DeviceStore.database('bob', db),
    pins: db.devicesDao,
    trust: FingerprintTrustStore(db),
  );

  Future<StanzaHandlerData> deliver(StanzaHandler handler, XMLNode encrypted) {
    final stanza = Stanza.message(
      from: '$sender/phone',
      to: me,
      id: 'offline',
      type: 'chat',
      children: [
        const MessageBodyData('fallback').toXML(),
        encrypted,
        XMLNode.xmlns(
          tag: 'delay',
          xmlns: delayedDeliveryXmlns,
          attributes: {'stamp': DateTime.now().toUtc().toIso8601String()},
        ),
      ],
    );
    return handler.callback(
      stanza,
      StanzaHandlerData(
        false,
        false,
        stanza,
        TypedMap<StanzaHandlerExtension>(),
      ),
    );
  }

  test(
    'cold PQ delivery opens the sealed device before login bootstrap',
    () async {
      final bob = await Omemo2Manager.open(openStore(), jid: me);
      final alice = await Omemo2Manager.open(
        InMemoryOmemo2Store(),
        jid: sender,
      );
      await alice.buildSession(
        me,
        bob.deviceId,
        (await bob.bundleToPublish(null))!,
      );
      final encrypted = PqEncryptedData(
        await alice.encrypt(recipients: [me], to: me, body: 'offline PQ'),
      ).toXml();

      // The stream may already be delivering messages while login is pending.
      _PendingPep? publisher;
      final pq = PqOmemoManager(
        omemoPubSub: () => publisher,
        store: openStore(),
      );
      final service = XmppService(pqOmemo: pq);
      StanzaHandler bind(String jid) =>
          service.bindPqIncoming(jid).getIncomingPreStanzaHandlers().single;
      expect(service.myJid, isNull);
      final wrong = await deliver(bind('other@example.org'), encrypted);
      expect(wrong.encryptionError, isA<PqDecryptFailure>());
      expect(wrong.stanza.firstTag('body'), isNull);
      expect(pq.ready, isFalse);
      final handler = bind(me);
      final state = await deliver(handler, encrypted);
      expect(state.encryptionError, isNull);
      expect(state.extensions.get<PqDecryptedData>(), isNotNull);
      expect(state.stanza.firstTag('body')?.innerText(), 'offline PQ');
      expect(pq.fingerprint, bob.fingerprint);
      final restored = pq.manager!;
      expect(await restored.hasSession(sender, alice.deviceId), isTrue);

      // Bootstrap must neither replace the live ratchet nor block a replay on PEP.
      publisher = _PendingPep();
      final bootstrap = pq.initialise(me);
      await publisher.started.future;
      expect(pq.manager, same(restored));
      final duplicate = await deliver(handler, encrypted);
      publisher.finish.complete();
      expect(await bootstrap, isFalse);
      expect(duplicate.encryptionError, isNull);
      expect(duplicate.extensions.get<PqDecryptedData>(), isNull);
      expect(duplicate.stanza.firstTag('body'), isNull);
    },
  );

  test('only eligible live group messages trigger PQ session repair', () async {
    const room = 'room@conference.example.org';
    final bob = await Omemo2Manager.open(openStore(), jid: me);
    final pep = _PendingPep();
    final pq = PqOmemoManager(omemoPubSub: () => pep, store: openStore());
    final service = XmppService(pqOmemo: pq);
    final handler = service
        .bindPqIncoming(me)
        .getIncomingPreStanzaHandlers()
        .single;
    // An ordinary message addressed to this device with no saved peer session.
    final encrypted = PqEncryptedData(
      Omemo2EncryptedMessage(
        sid: 17,
        keysByJid: {
          me: [Omemo2Key(rid: bob.deviceId, data: Uint8List(1), kex: false)],
        },
        payload: Uint8List(16),
        commit: Uint8List(64),
      ),
    ).toXml();

    Future<void> receive({bool archive = false, XMLNode? delay}) async {
      final stanza = Stanza.message(
        from: '$room/alice',
        type: 'groupchat',
        children: [
          const MessageBodyData('fallback').toXML(),
          encrypted,
          XMLNode.fromString(
            "<x xmlns='$mucUserXmlns'><item jid='$sender/phone'/></x>",
          ),
          ?delay,
        ],
      );
      final extensions = TypedMap<StanzaHandlerExtension>();
      if (archive) {
        extensions.set(
          MAMData(
            null,
            DelayedDeliveryData(JID.fromString(room), DateTime.utc(2026)),
          ),
        );
      }
      final state = await handler.callback(
        stanza,
        StanzaHandlerData(false, false, stanza, extensions),
      );
      expect(state.encryptionError, isA<PqDecryptFailure>());
      expect(state.encryptionError.toString(), contains('no session'));
    }

    await receive(); // No room policy or prior conversation authorizes a response.
    expect(pep.lookups, isEmpty);
    service.membership.updatePolicy(
      room,
      RoomInformation(
        jid: JID.fromString(room),
        name: 'room',
        features: ['muc_membersonly', 'muc_nonanonymous'],
      ),
    );
    await receive(archive: true);
    await receive(
      delay: XMLNode.xmlns(tag: 'delay', xmlns: delayedDeliveryXmlns),
    );
    expect(pep.lookups, isEmpty);
    await receive();
    await receive(); // One repair per sender device, not one per message.
    expect(pep.lookups, [(sender, 17)]);
  });

  test('a PQ delivery cannot create an identity for a new account', () async {
    final store = openStore();
    final service = XmppService(
      pqOmemo: PqOmemoManager(omemoPubSub: () => null, store: store),
    );
    final handler = service
        .bindPqIncoming(me)
        .getIncomingPreStanzaHandlers()
        .single;
    final encrypted = PqEncryptedData(
      Omemo2EncryptedMessage(
        sid: 1,
        keysByJid: {
          me: [Omemo2Key(rid: 2, data: utf8.encode('wrap'), kex: false)],
        },
        payload: utf8.encode('ciphertext'),
      ),
    ).toXml();
    final state = await deliver(handler, encrypted);
    expect(state.encryptionError, isA<PqDecryptFailure>());
    expect(state.stanza.firstTag('body'), isNull);
    expect(await store.sealed.load(), isNull);
  });

  test(
    'classic OMEMO can also open a delivery while login is pending',
    () async {
      final bob = await classic.AxolotlDevice.generateNewDevice(
        me,
        preKeyCount: 2,
      );
      final store = OmemoDeviceStore.database('bob', db);
      final id = await store.save(bob);
      final alice = classic.AxolotlOmemoManager(
        await classic.AxolotlDevice.generateNewDevice(sender, preKeyCount: 1),
        fetchDeviceList: (_) async => [id],
        fetchBundle: (_, _) => bob.toBundle(),
      );
      final message = await alice.onOutgoingStanza(
        classic.AxolotlOutgoingStanza(
          recipientJids: [me],
          payload: utf8.encode('offline OMEMO'),
        ),
      );
      final key = message.encryptedKeys[me]!.single;
      final encrypted = XMLNode.fromString('''
      <encrypted xmlns="$emeOmemo">
        <header sid="${await alice.getDeviceId()}">
          <key rid="$id" prekey="true">${key.value}</key>
          <iv>${base64Encode(message.iv!)}</iv>
        </header>
        <payload>${base64Encode(message.ciphertext!)}</payload>
      </encrypted>''');
      final service = XmppService(deviceStore: store);
      final handler = service
          .bindOmemo(me)
          .getIncomingPreStanzaHandlers()
          .singleWhere((h) => h.stanzaTag == 'message');
      expect(service.myJid, isNull);
      final state = await deliver(handler, encrypted);
      expect(state.encryptionError, isNull);
      expect(state.stanza.firstTag('body')?.innerText(), 'offline OMEMO');
      expect(await service.omemo!.getDeviceId(), id);
    },
  );
}
