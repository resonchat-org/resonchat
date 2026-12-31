// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_dart/omemo_dart.dart' show AxolotlDevice;

import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/defacto.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

class _Pep extends Fake implements PubSubManager {
  final items = <String, XMLNode>{};
  bool offline = false;
  int active = 0;
  int peak = 0;
  @override
  Future<Result<PubSubError, List<PubSubItem>>> getItems(
    JID jid,
    String node, {
    int? maxItems,
  }) async {
    if (node.startsWith(omemoDefactoBundlesNode)) {
      active++;
      if (active > peak) peak = active;
      await Future<void>.delayed(Duration.zero);
      active--;
    }
    final payload = items[node];
    if (payload == null) {
      return Result<PubSubError, List<PubSubItem>>(
        offline ? UnknownPubSubError() : NodeNotFoundError(),
      );
    }
    return Result<PubSubError, List<PubSubItem>>([
      PubSubItem(id: 'current', node: node, payload: payload),
    ]);
  }
}

void main() {
  final jid = JID.fromString('alice@example.org');
  late _Pep pep;
  late OmemoPubSub omemoPubSub;
  setUp(() {
    pep = _Pep();
    omemoPubSub = OmemoPubSub(pep);
  });

  test(
    'fallback lookup errors preserve malformed list and bundle failures',
    () async {
      pep.offline = true;
      pep.items[omemoDefactoDevicesNode] = XMLNode.fromString('<invalid/>');
      final unreadable = await omemoPubSub.resolveOmemoDevices(jid);
      expect(unreadable.listReadable, isFalse);
      expect(
        omemoPubSub.failures.get(Track.omemo, jid.toString()),
        KeyIssue.temporary,
      );

      omemoPubSub.failures.clear(jid.toString());
      pep.items[omemoDefactoDevicesNode] = XMLNode.fromString(
        deviceListToDefactoXml([1]).toXmlString(),
      );
      pep.items['$omemoDefactoBundlesNode:1'] = XMLNode.fromString(
        '<invalid/>',
      );
      final result = await omemoPubSub.resolveOmemoDevices(jid);
      expect(result.failures[1], KeyIssue.temporary);
    },
  );

  test(
    'missing nodes are keyless, inaccessible nodes and missing bundles are not',
    () async {
      final absent = await omemoPubSub.resolveOmemoDevices(jid);
      expect(absent.listReadable, isTrue);
      expect(absent.devices, isEmpty);
      pep.offline = true;
      expect(
        (await omemoPubSub.resolveOmemoDevices(jid)).listReadable,
        isFalse,
      );
      pep.offline = false;
      pep.items[omemoDefactoDevicesNode] = XMLNode.fromString(
        deviceListToDefactoXml([1]).toXmlString(),
      );
      expect(
        (await omemoPubSub.resolveOmemoDevices(jid)).listReadable,
        isFalse,
      );
    },
  );

  test(
    'never replace an unreadable device list with our device alone',
    () async {
      pep.offline = true;
      expect(
        await omemoPubSub.publishOwnOmemoDeviceIdIfNeeded(jid, 7),
        isFalse,
      );
      pep.items[omemoDefactoDevicesNode] = XMLNode.fromString('<invalid/>');
      expect(
        await omemoPubSub.publishOwnOmemoDeviceIdIfNeeded(jid, 7),
        isFalse,
      );
    },
  );

  test('parallel senders share one bounded bundle budget', () async {
    await Future.wait([
      for (var i = 1; i <= 12; i++) omemoPubSub.getOmemoBundle(jid, i),
    ]);
    expect(pep.peak, kBundleFetchConcurrency);
  });

  test(
    'the validated bundle supplies the reviewed identity and one session',
    () async {
      final device = await AxolotlDevice.generateNewDevice(
        jid.toString(),
        preKeyCount: 2,
      );
      final bundle = await device.toBundle();
      final id = bundle.deviceId;
      pep.items[omemoDefactoDevicesNode] = XMLNode.fromString(
        deviceListToDefactoXml([id]).toXmlString(),
      );
      pep.items['$omemoDefactoBundlesNode:$id'] = XMLNode.fromString(
        bundleToDefactoXml(bundle).toXmlString(),
      );
      final result = await omemoPubSub.resolveOmemoDevices(jid);
      expect(result.listReadable, isTrue);
      expect(result.fingerprint(id), bundle.fingerprint);
      expect(result.takeBundle(id)?.fingerprint, bundle.fingerprint);
      expect(result.takeBundle(id), isNull);
    },
  );
}
