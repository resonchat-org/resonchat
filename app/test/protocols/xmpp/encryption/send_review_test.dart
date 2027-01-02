// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

const own = 'me@example.org';
const alice = 'alice@example.org';
const bob = 'bob@example.org';
const room = 'group@rooms.example.org';

class _Lists extends Fake implements OmemoPubSub {
  @override
  final failures = KeyFailures();
  final ids = <String, Set<int>>{
    own: {},
    alice: {1},
    bob: {},
  };
  final _requests = <(String, Track)>[];
  Future<void>? gate;
  int get reads => _requests.length;
  int readsFor(String jid, Track track) =>
      _requests.where((request) => request == (jid, track)).length;

  bool _readList(JID jid, Track track) {
    final owner = jid.toString();
    _requests.add((owner, track));
    if (ids.containsKey(owner)) return true;
    failures.record(track, owner, null, KeyIssue.temporary, 'timeout');
    return false;
  }

  Map<int, KeyIssue> bundleFailures(JID jid) =>
      ids[jid.toString()]?.contains(99) == true ? {99: KeyIssue.temporary} : {};
  @override
  Future<ClassicDeviceList> resolveOmemoDevices(JID jid) async {
    await gate;
    return ClassicDeviceList(
      (ids[jid.toString()] ?? <int>{}).difference({99}),
      failures: bundleFailures(jid),
      listReadable: _readList(jid, Track.omemo),
    );
  }

  @override
  Future<({Set<int> devices, bool listReadable})> fetchPqDeviceIds(
    JID jid,
  ) async {
    await gate;
    return (
      devices: ids[jid.toString()] ?? <int>{},
      listReadable: _readList(jid, Track.pqOmemo),
    );
  }
}

class _Pq extends Fake implements PqOmemoManager {
  @override
  bool get ready => true;
  @override
  int get deviceId => 100;
  @override
  void attachCapabilities(CapabilityService capabilities) {}
  @override
  Future<bool> prepareDevices(String owner, Set<int> ids) async =>
      !ids.contains(99);
  @override
  KeyIssue? failureFor(String owner, int id) =>
      id == 99 ? KeyIssue.temporary : null;
}

class _Service extends XmppService {
  _Service(AccountDatabase db, FingerprintTrustStore trust)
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
  test(
    'refresh only restores staged trust for the same unchanged fingerprint',
    () {
      final choices = ReviewChoices();
      const row = PeerFingerprintRow(
        peerJid: alice,
        deviceId: 1,
        omemo2: true,
        fingerprint: 'aa',
        displayFingerprint: 'hybrid',
        trust: FingerprintTrust.undecided,
      );
      choices.stage(row, row.trust, FingerprintTrust.verified);
      expect(choices.choice(row), FingerprintTrust.verified);
      choices.stage(row, row.trust, FingerprintTrust.blind);
      expect(choices.choice(row.copyWith()), FingerprintTrust.blind);
      expect(choices.choice(row.copyWith(displayFingerprint: 'other')), isNull);
      expect(
        choices.choice(row.copyWith(trust: FingerprintTrust.untrusted)),
        isNull,
      );
      choices.stage(
        row.copyWith(trust: FingerprintTrust.blind),
        row.trust,
        FingerprintTrust.undecided,
      );
      expect(choices.choice(row), FingerprintTrust.blind);
      final verified = row.copyWith(trust: FingerprintTrust.verified);
      choices.stage(verified, verified.trust, FingerprintTrust.blind);
      expect(choices.choice(verified), FingerprintTrust.blind);
      choices.stage(
        row.copyWith(trust: FingerprintTrust.blind),
        verified.trust,
        FingerprintTrust.verified,
      );
      expect(choices.choice(verified), isNull);
    },
  );
  for (final track in [Track.omemo, Track.pqOmemo]) {
    group(track.name, () {
      late AccountDatabase db;
      late FingerprintTrustStore trust;
      late _Service service;
      late _Lists lists;
      late CapabilityService caps;
      late SendConsent consent;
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
        db = AccountDatabase(NativeDatabase.memory());
        trust = FingerprintTrustStore(db, blindTrustEnabled: () async => false);
        lists = _Lists();
        caps = CapabilityService(
          omemoPubSub: () => lists,
          ourDeviceId: () async => 100,
        );
        service = _Service(db, trust)..attachCapabilities(caps);
        consent = SendConsent(db, room, track);
        await device(alice, 1, FingerprintTrust.verified);
      });
      tearDown(() => db.close());

      test(
        'security exclusions never prompt, even on the first send',
        () async {
          await trust.requireVerification(alice, 'aa1', 'previous');
          await device(alice, 2, FingerprintTrust.verified);
          lists.ids[alice]!.add(2);
          final preparation = SendPreparation();
          expect(
            await service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              preparation: preparation,
              review: (_) => fail('no decision required'),
            ),
            [alice],
          );
          final withoutConflict = SendPreparation();
          lists.ids[alice] = {2};
          service.invalidateCapabilities(JID.fromString(alice));
          expect(
            await service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              preparation: withoutConflict,
            ),
            [alice],
          );
          expect(preparation.scope, isNotNull);
          expect(preparation.scope, withoutConflict.scope);
        },
      );

      test(
        'a slow unchanged key lookup sends without opening a review',
        () async {
          final pending = Completer<void>();
          lists.gate = pending.future;
          var reviewed = false;
          final send = service.prepareEncryptedSend(
            alice,
            track,
            group: false,
            review: (_) async {
              reviewed = true;
              return false;
            },
          );
          await Future<void>.delayed(const Duration(milliseconds: 350));
          pending.complete();
          expect(await send, [alice]);
          expect(reviewed, isFalse);
        },
      );

      test(
        'a failed lookup cannot bypass an active undecided device',
        () async {
          await device(alice, 99, FingerprintTrust.undecided);
          lists.ids[alice]!.add(99);
          const key = (jid: alice, device: 99);
          expect(
            await service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              review: (request) async {
                expect(request.unavailableDecisions[key], 'aa99');
                await SendConsent(
                  db,
                  alice,
                  track,
                ).rememberIssues(request.tokens);
                return false;
              },
            ),
            isNull,
          );
          await expectLater(
            service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              review: (_) async => true,
            ),
            throwsA(isA<SendKeysUnavailable>()),
          );
          expect(
            await service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              review: (request) async {
                expect(request.available[alice], {1});
                await trust.setTrust(alice, 'aa99', FingerprintTrust.untrusted);
                return true;
              },
            ),
            [alice],
          );
        },
      );

      test('a lone changed identity blocks sending without a review', () async {
        await trust.requireVerification(alice, 'aa1', 'previous');
        await expectLater(
          service.prepareEncryptedSend(
            alice,
            track,
            group: false,
            review: (_) => fail('no decision required'),
          ),
          throwsA(isA<SendKeysUnavailable>()),
        );
      });

      test(
        'a blocked new member does not require or receive approval',
        () async {
          await consent.approve([alice]);
          service.members.add(bob);
          await device(bob, 2, FingerprintTrust.verified);
          lists.ids[bob] = {2};
          await trust.requireVerification(bob, 'aa2', 'previous');
          expect(
            await service.prepareEncryptedSend(
              room,
              track,
              group: true,
              review: (_) => fail('no decision required'),
            ),
            [alice],
          );
          expect(await consent.approvedMembers(), [alice]);
        },
      );

      test(
        'an undecided device still requires a decision beside a conflict',
        () async {
          await trust.requireVerification(alice, 'aa1', 'previous');
          await device(alice, 2, FingerprintTrust.undecided);
          lists.ids[alice]!.add(2);
          var prompts = 0;
          expect(
            await service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              review: (request) async {
                prompts++;
                expect(request.available[alice], {2});
                expect(request.issues, {
                  (jid: alice, device: 1): KeyIssue.security,
                });
                expect(request.tokens, isEmpty);
                await trust.setTrust(alice, 'aa2', FingerprintTrust.blind);
                return true;
              },
            ),
            [alice],
          );
          expect(prompts, 1);
        },
      );
      test('offline approval requires stored identities and rechecks the recipient set', () async {
        final local = SendPreparation(localOwner: own);
        expect(
          await service.prepareEncryptedSend(
            bob,
            track,
            group: false,
            preparation: local,
          ),
          isNull,
        );
        expect(local.scope, isNull);
        expect(
          await service.prepareEncryptedSend(
            alice,
            track,
            group: false,
            preparation: local,
          ),
          [alice],
        );
        expect(lists.reads, 0);
        final saved = local.scope!;
        expect(
          await service.prepareEncryptedSend(
            alice,
            track,
            group: false,
            preparation: SendPreparation(expectedScope: saved),
          ),
          [alice],
        );
        lists.ids[alice]!.add(2);
        await device(alice, 2, FingerprintTrust.verified);
        service.invalidateCapabilities(JID.fromString(alice));
        await expectLater(
          service.prepareEncryptedSend(
            alice,
            track,
            group: false,
            preparation: SendPreparation(expectedScope: saved),
          ),
          throwsA(isA<SendKeysUnavailable>()),
        );
      });

      test('a new identity conflict revokes a prepared send', () async {
        final preparation = SendPreparation();
        expect(
          await service.prepareEncryptedSend(
            alice,
            track,
            group: false,
            preparation: preparation,
          ),
          [alice],
        );
        await trust.requireVerification(alice, 'aa1', 'previous');
        final result = await service.sendOnTrack(
          JID.fromString(alice),
          'test',
          track: track,
          preparation: preparation,
        );
        expect(result.sent, isFalse);
      });

      test('a prepared send cannot reuse approval after a trust change or device push', () async {
        for (final changeTrust in [false, true]) {
          final preparation = SendPreparation();
          expect(
            await service.prepareEncryptedSend(
              alice,
              track,
              group: false,
              preparation: preparation,
            ),
            [alice],
          );
          final reads = lists.reads;
          if (changeTrust) {
            await trust.setTrust(alice, 'aa1', FingerprintTrust.untrusted);
          } else {
            service.invalidateCapabilities(JID.fromString(alice));
          }
          for (var attempt = 0; attempt < 2; attempt++) {
            final result = await service.sendOnTrack(
              JID.fromString(alice),
              'test',
              track: track,
              preparation: preparation,
            );
            expect(result.sent, isFalse);
            expect(lists.reads, reads);
          }
        }
      });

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
              await consent.rememberIssues(review.tokens);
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
        expect(await consent.hasRemindersDisabled(), isFalse);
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

      test('unreadable lists require consent and retry without losing the working member', () async {
        service.members.add(bob);
        lists.ids.remove(bob);
        expect(
          await service.prepareEncryptedSend(room, track, group: true),
          isNull,
        );
        expect(
          await service.prepareEncryptedSend(
            room,
            track,
            group: true,
            review: (request) async {
              expect(
                request.issues[(jid: bob, device: null)],
                KeyIssue.temporary,
              );
              expect(request.available[alice], {1});
              return true;
            },
          ),
          [alice],
        );
        expect(
          await service.prepareEncryptedSend(room, track, group: true),
          isNull,
        );
      });
      test('remembered exclusions expire on recovery and do not cover a later loss', () async {
        service.members.add(bob);
        expect(
          await service.prepareEncryptedSend(
            room,
            track,
            group: true,
            review: (request) async {
              await consent.rememberIssues(request.tokens);
              return true;
            },
          ),
          [alice],
        );
        expect(await service.prepareEncryptedSend(room, track, group: true), [
          alice,
        ]);
        lists.ids[bob] = {2};
        await device(bob, 2, FingerprintTrust.verified);
        caps.invalidate(JID.fromString(bob));
        expect(await service.prepareEncryptedSend(room, track, group: true), [
          alice,
          bob,
        ]);
        lists.ids[bob] = {};
        caps.invalidate(JID.fromString(bob));
        expect(
          await service.prepareEncryptedSend(room, track, group: true),
          isNull,
        );
      });
      test(
        'no recipient cannot be overridden by approving the review',
        () async {
          expect(
            await service.prepareEncryptedSend(bob, track, group: false),
            isNull,
          );
          await expectLater(
            service.prepareEncryptedSend(
              bob,
              track,
              group: false,
              review: (_) async => true,
            ),
            throwsA(isA<SendKeysUnavailable>()),
          );
        },
      );

      test('a failed secondary device permits a reviewed send only to working devices', () async {
        lists.ids[alice] = {1, 99};
        expect(
          await service.prepareEncryptedSend(alice, track, group: false),
          isNull,
        );
        expect(
          await service.prepareEncryptedSend(
            alice,
            track,
            group: false,
            review: (review) async {
              expect(review.issues, {
                (jid: alice, device: 99): KeyIssue.temporary,
              });
              expect(review.available[alice], {1});
              expect(review.keyless, isEmpty);
              return true;
            },
          ),
          [alice],
        );
        expect(
          await service.prepareEncryptedSend(alice, track, group: false),
          isNull,
        );
      });
      test('only an explicit send immediately retries a temporarily unreadable list', () async {
        await device(bob, 2, FingerprintTrust.verified);
        lists.ids.remove(bob);
        expect(
          await service.prepareEncryptedSend(
            bob,
            track,
            group: false,
            review: (review) async {
              expect(
                review.issues[(jid: bob, device: null)],
                KeyIssue.temporary,
              );
              return false;
            },
          ),
          isNull,
        );
        expect(lists.readsFor(bob, track), 1);

        lists.ids[bob] = {2};
        expect(
          await service.prepareEncryptedSend(bob, track, group: false),
          isNull,
        );
        expect(lists.readsFor(bob, track), 1);

        expect(
          await service.prepareEncryptedSend(
            bob,
            track,
            group: false,
            review: (_) async => true,
          ),
          [bob],
        );
        expect(lists.readsFor(bob, track), 2);
      });

      test('manual refresh retries a temporarily unreadable list in the same review', () async {
        await device(bob, 2, FingerprintTrust.verified);
        lists.ids.remove(bob);
        var reviews = 0;
        expect(
          await service.prepareEncryptedSend(
            bob,
            track,
            group: false,
            review: (review) async {
              reviews++;
              expect(
                review.issues[(jid: bob, device: null)],
                KeyIssue.temporary,
              );
              expect(lists.readsFor(bob, track), 1);
              lists.ids[bob] = {2};
              final updated = await review.refresh!(bob);
              expect(updated!.available[bob], {2});
              expect(updated.issues, isEmpty);
              return true;
            },
          ),
          [bob],
        );
        expect(reviews, 1);
        expect(lists.readsFor(bob, track), 2);
      });

      test(
        'manual refresh returns the recovered devices for confirmation',
        () async {
          expect(
            await service.prepareEncryptedSend(
              bob,
              track,
              group: false,
              review: (review) async {
                expect(review.keyless, {bob});
                await device(bob, 2, FingerprintTrust.verified);
                lists.ids[bob] = {2};
                final updated = await review.refresh!(bob);
                expect(updated!.available[bob], {2});
                expect(updated.issues, isEmpty);
                return true;
              },
            ),
            [bob],
          );
        },
      );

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
