// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_dart/omemo_dart.dart' as classic;
import 'package:omemo_pq/omemo_pq.dart';

import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pin_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';

class _PendingPep extends Fake implements OmemoPubSub {
  final started = Completer<void>();
  final finish = Completer<void>();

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
  late AppDatabase db;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  AppOmemo2Store openStore() => AppOmemo2Store(
    sealed: Omemo2DeviceStore.database('bob', db),
    pins: Omemo2PqPinDatabase(db),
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
