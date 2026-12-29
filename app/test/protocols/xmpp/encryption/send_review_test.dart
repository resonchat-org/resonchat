// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';

const own = 'me@example.org';
const alice = 'alice@example.org';
const bob = 'bob@example.org';
const room = 'group@rooms.example.org';

class _Lists extends Fake implements OmemoPubSub {
  final ids = <String, Set<int>>{
    own: {},
    alice: {1},
    bob: {},
  };
  var reads = 0;
  @override
  Future<ClassicDeviceList> resolveOmemoDevices(JID jid) async {
    reads++;
    return ClassicDeviceList(
      ids[jid.toString()] ?? <int>{},
      listReadable: ids.containsKey(jid.toString()),
    );
  }

  @override
  Future<({Set<int> devices, bool listReadable})> fetchPqDeviceIds(
    JID jid,
  ) async => (
    devices: ids[jid.toString()] ?? <int>{},
    listReadable: ids.containsKey(jid.toString()),
  );
}

class _Pq extends Fake implements PqOmemoManager {
  @override
  bool get ready => true;
  @override
  int get deviceId => 100;
  @override
  void attachCapabilities(CapabilityService capabilities) {}
  @override
  Future<bool> prepareDevices(String owner, Set<int> ids) async => true;
}

class _Service extends XmppService {
  _Service(AppDatabase db, FingerprintTrustStore trust)
    : super(accountDb: db, fingerprintTrust: trust, pqOmemo: _Pq());
  @override
  String get myJid => own;
  List<String> members = [alice];
  void Function()? onMembers;
  @override
  Future<List<String>> encryptionMembers(String room) async {
    onMembers?.call();
    return [...members];
  }
}

void main() {
  for (final track in [Track.omemo, Track.pqOmemo]) {
    group(track.name, () {
      late AppDatabase db;
      late FingerprintTrustStore trust;
      late _Service service;
      late _Lists lists;
      late CapabilityService caps;
      late GroupConsent consent;
      Future<void> device(String jid, int id, FingerprintTrust status) async {
        await trust.rememberDevice(
          jid: jid,
          deviceId: id,
          fingerprint: 'aa$id',
          omemo2: track == Track.pqOmemo,
        );
        await trust.setTrust(jid, 'aa$id', status);
      }

      setUp(() async {
        db = AppDatabase(NativeDatabase.memory());
        trust = FingerprintTrustStore(db, blindTrustEnabled: () async => false);
        lists = _Lists();
        caps = CapabilityService(
          omemoPubSub: () => lists,
          ourDeviceId: () async => 100,
        );
        service = _Service(db, trust)..attachCapabilities(caps);
        consent = GroupConsent(db, room, track);
        await device(alice, 1, FingerprintTrust.verified);
      });
      tearDown(() => db.close());

      test(
        'warmup shares discovery, does not approve and never opens a dialog',
        () async {
          await service.prepareEncryptedSend(
            room,
            track,
            group: true,
            warmOnly: true,
            review: (_) => fail('unexpected review'),
          );
          final count = lists.reads;
          expect(
            await service.prepareEncryptedSend(room, track, group: true),
            isNull,
          );
          final result = await service.prepareEncryptedSend(
            room,
            track,
            group: true,
            review: (review) async {
              expect(review.added, {alice});
              expect(review.track, track);
              return true;
            },
          );
          expect(result, [alice]);
          expect(lists.reads, count);
          expect(await service.prepareEncryptedSend(room, track, group: true), [
            alice,
          ]);
        },
      );

      test(
        'a new trusted member during confirmation is not silently approved',
        () async {
          await device(bob, 1, FingerprintTrust.blind);
          lists.ids[bob] = {1};
          await expectLater(
            service.prepareEncryptedSend(
              room,
              track,
              group: true,
              review: (_) async {
                service.members.add(bob);
                return true;
              },
            ),
            throwsA(isA<SendKeysUnavailable>()),
          );
          expect(
            await service.prepareEncryptedSend(room, track, group: true),
            isNull,
          );
        },
      );

      test('reliable empty list permits explicit exclusion only until a key appears', () async {
        service.members.add(bob);
        expect(
          await service.prepareEncryptedSend(
            room,
            track,
            group: true,
            review: (review) async {
              expect(review.keyless, {bob});
              await consent.saveExcluded({bob});
              return true;
            },
          ),
          [alice],
        );
        lists.ids[bob] = {2};
        caps.invalidate(JID.fromString(bob));
        await device(bob, 2, FingerprintTrust.undecided);
        expect(
          await service.prepareEncryptedSend(room, track, group: true),
          isNull,
        );
        expect(await consent.excluded(), isEmpty);
        await trust.setTrust(bob, 'aa2', FingerprintTrust.blind);
        expect(await service.prepareEncryptedSend(room, track, group: true), [
          alice,
          bob,
        ]);
      });

      if (track == Track.pqOmemo) {
        test(
          'a single-device PQ self-chat needs no keyless exception',
          () async {
            lists.ids[own] = {100};
            expect(
              await service.prepareEncryptedSend(own, track, group: false),
              [own],
            );
          },
        );
      }

      test(
        'a device push after discovery invalidates only affected sends',
        () async {
          await consent.approve([alice]);
          var reads = 0;
          service.onMembers = () {
            if (++reads == 2) caps.invalidate(JID.fromString(alice));
          };
          await expectLater(
            service.prepareEncryptedSend(room, track, group: true),
            throwsA(isA<SendKeysUnavailable>()),
          );
          service.onMembers = () => caps.invalidate(JID.fromString(bob));
          expect(await service.prepareEncryptedSend(room, track, group: true), [
            alice,
          ]);
        },
      );

      test('an unreadable list is never a keyless member', () async {
        service.members.add(bob);
        lists.ids.remove(bob);
        await expectLater(
          service.prepareEncryptedSend(
            room,
            track,
            group: true,
            review: (_) => fail('unreliable list'),
          ),
          throwsA(isA<SendKeysUnavailable>()),
        );
      });

      test(
        'pending other own device blocks even with verified recipient',
        () async {
          lists.ids[own] = {3};
          await device(own, 3, FingerprintTrust.undecided);
          expect(
            await service.prepareEncryptedSend(alice, track, group: false),
            isNull,
          );
          expect(
            await service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              review: (_) async {
                await trust.setTrust(own, 'aa3', FingerprintTrust.untrusted);
                return true;
              },
            ),
            [alice],
          );
        },
      );
    });
  }
}
