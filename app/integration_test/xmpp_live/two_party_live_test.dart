// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Live two-party XMPP scenario against an explicitly authorized test server.
//
// Two dedicated accounts establish a mutual roster subscription and publish /
// trust both OMEMO tracks while online. The receiver account has a second,
// independent client installation (another published OMEMO/PQ device) that
// stays offline during all sends. That second installation receives nothing
// from the server's offline store or live delivery; its only possible source
// for the new messages is the account's MAM archive. It lets the scenario tell
// apart:
//
//   * server offline-store delivery (the primary receiver reconnects first);
//   * an actual account MAM query (the durable catch-up cursor advances and
//     archive events are observed);
//   * real archive ingestion and decryption (the archive-only installation has
//     no live copy, and still stores the decrypted classic and PQ messages once
//     from account catch-up).
//
// A successful discovery or query is never treated as proof of decryption:
// archive events must carry the opened body and expected track, and the row
// must exist in the receiving database. Each new message must exist exactly
// once after an observation window. A plaintext downgrade or duplicate fails.
//
// Opt-in and all configuration come from the environment; see README.md.
// Without RESONCHAT_XMPP_LIVE=1 this test is skipped and touches no network.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:resonchat/domain/account/account.dart' show ConnectionStatus;
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

import 'xmpp_live_plan.dart';
import 'xmpp_live_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final config = LiveRunConfig.fromEnvironment(Platform.environment);
  if (!config.optedIn) {
    // ignore: avoid_print
    print('[xmpp-live] ${config.skipReason}');
  }

  testWidgets(
    'two-party OMEMO and PQ: trust, offline store, archive ingestion',
    (tester) async {
      expect(
        config.optedIn,
        isTrue,
        reason: 'live opt-in handshake did not reach the test body',
      );
      expect(config.problem, isNull, reason: config.problem);

      // ignore: avoid_print
      print('[xmpp-live] two-party run=${config.runId} $config');

      final harness = await LiveHarness.start(config);
      try {
        final accounts = config.twoPartyAccounts;
        final a = await harness.openClient(accounts[0]);
        final b = await harness.openClient(accounts[1]);
        // Same account and same JID as b; a separate installation/device whose
        // database is never touched by live or offline-store deliveries. Its
        // local state is disposable and reset per run, so the offline messages
        // are its first classic/PQ messages (one prekey use, deterministic).
        final archiveSlot = '${accounts[1]}-archive';
        await harness.resetClientSlot(archiveSlot);
        final bArchive = await harness.openClient(
          accounts[1],
          slot: archiveSlot,
        );

        await harness.connectClient(a);
        await harness.connectClient(b);
        await harness.establishMutualTrust(a, b);
        await harness.waitForEncryptionReady(a, b);

        String marker(String kind) =>
            liveMarker(runId: config.runId, kind: kind);
        final warmOmAToB = marker('warm-om-a2b');
        final warmPqAToB = marker('warm-pq-a2b');
        final warmOmBToA = marker('warm-om-b2a');
        final warmPqBToA = marker('warm-pq-b2a');
        final offlineOm = marker('offline-om-a2b');
        final offlinePq = marker('offline-pq-a2b');
        final expectedTracks = <String, String>{
          warmOmAToB: 'OM',
          warmPqAToB: 'PQ',
          warmOmBToA: 'OM',
          warmPqBToA: 'PQ',
          offlineOm: 'OM',
          offlinePq: 'PQ',
        };
        // The archive-only installation is registered after the online
        // warm-ups, so it is a recipient of the offline messages only.
        final archiveTracks = <String, String>{
          offlineOm: 'OM',
          offlinePq: 'PQ',
        };

        // --- online trust and session establishment ------------------------
        await harness.sendDirect(
          a,
          b,
          warmOmAToB,
          Track.omemo,
          label: 'warm-up classic A→B',
        );
        await harness.waitForMarkers(
          [b],
          [warmOmAToB],
          label: 'warm-up classic A→B',
        );
        await harness.sendDirect(
          a,
          b,
          warmPqAToB,
          Track.pqOmemo,
          label: 'warm-up PQ A→B',
        );
        await harness.waitForMarkers(
          [b],
          [warmPqAToB],
          label: 'warm-up PQ A→B',
        );
        await harness.sendDirect(
          b,
          a,
          warmOmBToA,
          Track.omemo,
          label: 'warm-up classic B→A',
        );
        await harness.waitForMarkers(
          [a],
          [warmOmBToA],
          label: 'warm-up classic B→A',
        );
        await harness.sendDirect(
          b,
          a,
          warmPqBToA,
          Track.pqOmemo,
          label: 'warm-up PQ B→A',
        );
        await harness.waitForMarkers(
          [a],
          [warmPqBToA],
          label: 'warm-up PQ B→A',
        );

        // --- register the second receiver installation after warm-ups ------
        // It publishes a second receiver device, so the offline messages are
        // encrypted to it, but it is registered only after the warm-ups. That
        // makes the two offline messages its first classic/PQ messages (one
        // prekey use each), and it stays offline until the archive-only phase.
        await harness.connectClient(bArchive);
        final archiveOmemoId = await bArchive.session.xmpp.ensureOmemoDevice();
        final archivePqId = bArchive.session.xmpp.pqOmemo?.deviceId;
        harness.check(
          'second receiver device published classic and PQ device ids',
          archiveOmemoId > 0 && archivePqId != null && archivePqId > 0,
          'omemo=$archiveOmemoId pq=${archivePqId ?? '-'}',
        );
        await harness.waitForCheck(
          'A discovers both receiver devices on the classic and PQ PEP lists',
          () async {
            final ids = await harness.peerDeviceIds(a, bArchive);
            return ids.omemo.contains(archiveOmemoId) &&
                ids.pq.contains(archivePqId);
          },
          diagnose: () async {
            final ids = await harness.peerDeviceIds(a, bArchive);
            return 'seen omemo=${ids.omemo} pq=${ids.pq}; '
                'expected omemo=$archiveOmemoId pq=$archivePqId';
          },
        );
        final archiveCursorStart = await harness.accountMamCursor(bArchive);
        // From here on this installation is offline until the archive-only
        // phase. Its initial catch-up cursor is after the online warm-ups and
        // before the offline messages.
        await harness.disconnectClient(bArchive);
        // Re-check both directions now that the receiver account advertises
        // two devices; the offline send must reach the new one too.
        await harness.waitForEncryptionReady(a, b);

        // --- primary receiver goes offline ---------------------------------
        await harness.disconnectClient(b);
        harness.check(
          'both receiver installations are disconnected before offline sends',
          b.session.xmpp.state == ConnectionStatus.disconnected &&
              bArchive.session.xmpp.state == ConnectionStatus.disconnected,
          'primary=${b.session.xmpp.state} '
              'archive=${bArchive.session.xmpp.state}',
        );
        // Presence is an extra signal only: with two installations for one
        // account it can lag or keep a stale resource after disconnect. The
        // required offline evidence is both session states plus the receiver
        // databases holding no copy until reconnect.
        var observedOffline = false;
        final presenceDeadline = DateTime.now().add(
          const Duration(seconds: 10),
        );
        while (DateTime.now().isBefore(presenceDeadline)) {
          if (a.session.xmpp.presence.of(b.jid) == null) {
            observedOffline = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (observedOffline) {
          harness.pass('A observes the receiver account offline in presence');
        } else {
          harness.skip(
            'A observes the receiver account offline in presence',
            'both receiver sessions are disconnected, but A still shows a '
                'presence resource for the account (multi-installation '
                'presence can lag); offline delivery is still verified from '
                'the disconnected sessions and the missing receiver rows',
          );
        }

        // --- send new messages while the receiver is offline ---------------
        await harness.sendDirect(
          a,
          b,
          offlineOm,
          Track.omemo,
          label: 'offline classic A→B',
        );
        await harness.sendDirect(
          a,
          b,
          offlinePq,
          Track.pqOmemo,
          label: 'offline PQ A→B',
        );
        final aRowsBeforeReconnect = await harness.allRows(a);
        final aOfflineTracks = liveTrackViolations(aRowsBeforeReconnect, {
          offlineOm: 'OM',
          offlinePq: 'PQ',
        });
        harness.check(
          'sender stored both offline sends on the requested encrypted tracks',
          aOfflineTracks.isEmpty,
          aOfflineTracks.isEmpty
              ? 'classic=OM, pq=PQ'
              : aOfflineTracks.join(', '),
        );
        final bRowsWhileOffline = await harness.allRows(b);
        harness.check(
          'the offline receiver held no copy before reconnecting',
          liveRowCount(bRowsWhileOffline, offlineOm) == 0 &&
              liveRowCount(bRowsWhileOffline, offlinePq) == 0,
          'classic=${liveRowCount(bRowsWhileOffline, offlineOm)} '
              'pq=${liveRowCount(bRowsWhileOffline, offlinePq)}',
        );

        // --- primary receiver reconnects: offline store + MAM query --------
        final bCursorBefore = await harness.accountMamCursor(b);
        final bEventCountBefore = b.inbound.length;
        await harness.connectClient(b, action: 'reconnected');
        await harness.waitForMarkers(
          [b],
          [offlineOm, offlinePq],
          label: 'offline messages recovered by the primary receiver',
        );
        final bNewEvents = b.inbound.sublist(bEventCountBefore);
        final bCursorAfter = await harness.accountMamCursor(b);
        final bQueryAdvanced =
            bCursorAfter.id != bCursorBefore.id ||
            bCursorAfter.ts != bCursorBefore.ts;
        harness.check(
          'primary receiver: account MAM catch-up query ran after reconnect '
              '(cursor advanced)',
          bQueryAdvanced,
          'beforeTs=${bCursorBefore.ts ?? '-'} '
              'afterTs=${bCursorAfter.ts ?? '-'}',
        );
        final bArchiveEvents = bNewEvents
            .where((event) => event.fromArchive)
            .toList();
        if (bArchiveEvents.isNotEmpty) {
          harness.pass(
            'primary receiver: account MAM catch-up produced archive events',
            liveArchiveShape(bNewEvents),
          );
        } else if (bQueryAdvanced) {
          harness.skip(
            'primary receiver: account MAM catch-up produced archive events',
            'the query advanced the cursor, but no archive InboundMessage '
                'events were emitted on this reconnect',
          );
        } else {
          harness.skip(
            'primary receiver: account MAM catch-up produced archive events',
            'no cursor advance and no archive events; account MAM was not '
                'exercised on this reconnect',
          );
        }

        for (final entry in {
          'classic': (offlineOm, 'OM'),
          'PQ': (offlinePq, 'PQ'),
        }.entries) {
          final (markerValue, track) = entry.value;
          final liveOpened = liveSawDecryptedLive(
            b.inbound,
            markerValue,
            track,
          );
          final archiveOpened = liveSawDecryptedCatchUp(
            b.inbound,
            markerValue,
            track,
          );
          final firstPath = liveFirstDecryptedPath(
            b.inbound,
            markerValue,
            track,
          );
          final shape = liveArchiveShape(bNewEvents);
          harness.check(
            'offline ${entry.key} message was decrypted on reconnect',
            liveOpened || archiveOpened,
            'liveDecrypted=$liveOpened archiveDecrypted=$archiveOpened '
                'firstPath=$firstPath $shape',
          );
          harness.check(
            'offline ${entry.key} first decrypted path is a real delivery '
                'path',
            firstPath == 'live' || (firstPath == 'archive' && archiveOpened),
            'firstPath=$firstPath liveDecrypted=$liveOpened '
                'archiveDecrypted=$archiveOpened',
          );
          if (liveOpened) {
            harness.pass(
              'primary receiver: offline ${entry.key} message was delivered '
              'and decrypted live from the server offline store',
            );
          } else {
            harness.skip(
              'primary receiver: offline ${entry.key} live offline-store '
                  'delivery',
              'not observed as a decrypted path on this reconnect (the stored '
                  'row was first opened by $firstPath); $shape',
            );
          }
          if (archiveOpened) {
            harness.pass(
              'primary receiver: offline ${entry.key} message was decrypted '
              'through account MAM archive catch-up',
            );
          } else {
            harness.skip(
              'primary receiver: offline ${entry.key} account archive '
                  'catch-up decryption',
              'not observed on this reconnect; $shape',
            );
          }
        }

        final bRowsAfterReconnect = await harness.allRows(b);
        for (final entry in {offlineOm: 'OM', offlinePq: 'PQ'}.entries) {
          final rows = liveRowsForMarker(bRowsAfterReconnect, entry.key);
          final row = rows.length == 1 ? rows.single : null;
          final expected = expectedTracks[entry.key]!;
          harness.check(
            'new message decrypted once on ${entry.value} at ${b.label}',
            row != null &&
                row.incoming &&
                !row.decryptionFailed &&
                trackMatches(row.encMode, expected) &&
                (row.sender == a.jid || row.sender.startsWith('${a.jid}/')),
            row == null
                ? 'rows=${rows.length}'
                : 'enc=${row.encMode} sender=${row.sender} '
                      'incoming=${row.incoming}',
          );
        }

        // --- archive-only receiver: the archive is the only possible source --
        final archiveCursorBefore = await harness.accountMamCursor(bArchive);
        final archiveEventCountBefore = bArchive.inbound.length;
        await harness.connectClient(
          bArchive,
          action: 'reconnected (archive-only)',
        );
        await harness.waitForMarkers(
          [bArchive],
          archiveTracks.keys.toList(),
          label: 'archive-only receiver recovered encrypted messages',
        );
        final archiveNewEvents = bArchive.inbound.sublist(
          archiveEventCountBefore,
        );
        final archiveCursorAfter = await harness.accountMamCursor(bArchive);
        harness.check(
          'archive-only receiver: account MAM catch-up query ran after '
              'reconnect (cursor advanced)',
          archiveCursorAfter.id != archiveCursorBefore.id ||
              archiveCursorAfter.ts != archiveCursorBefore.ts ||
              archiveCursorStart.id != archiveCursorAfter.id,
          'beforeTs=${archiveCursorBefore.ts ?? '-'} '
              'afterTs=${archiveCursorAfter.ts ?? '-'}',
        );
        harness.check(
          'archive-only receiver: account catch-up events were observed on '
          'this reconnect',
          archiveNewEvents.any((event) => event.fromArchive && event.catchUp),
          liveArchiveShape(archiveNewEvents),
        );
        final archiveRows = await harness.allRows(bArchive);
        for (final entry in archiveTracks.entries) {
          final markerValue = entry.key;
          final track = entry.value;
          final catchUpOpened = liveSawDecryptedCatchUp(
            bArchive.inbound,
            markerValue,
            track,
          );
          final liveSeen = liveSawLiveDelivery(bArchive.inbound, markerValue);
          final firstPath = liveFirstDecryptedPath(
            bArchive.inbound,
            markerValue,
            track,
          );
          final rows = liveRowsForMarker(archiveRows, markerValue);
          final row = rows.length == 1 ? rows.single : null;
          harness.check(
            'archive-only receiver: ${entry.key} classic/PQ message was '
                'ingested and decrypted from account archive catch-up',
            catchUpOpened &&
                !liveSeen &&
                firstPath == 'archive' &&
                row != null &&
                row.incoming &&
                !row.decryptionFailed &&
                trackMatches(row.encMode, track) &&
                (row.sender == a.jid || row.sender.startsWith('${a.jid}/')),
            'firstPath=$firstPath catchUpOpened=$catchUpOpened '
                'liveSeen=$liveSeen rows=${rows.length} '
                'enc=${row?.encMode ?? '-'} '
                'shape=${liveArchiveShape(archiveNewEvents)}',
          );
        }

        // No silent plaintext fallback: every row for the current markers on
        // both ends must carry the track it was requested on, never NO.
        final failedDecrypt = <String>[];
        for (final client in [a, b]) {
          final rows = await harness.allRows(client);
          for (final row in rows) {
            if (expectedTracks.containsKey(row.body) && row.decryptionFailed) {
              failedDecrypt.add('${client.label}:${row.body}');
            }
          }
        }
        harness.check(
          'no current marker was stored as undecryptable',
          failedDecrypt.isEmpty,
          failedDecrypt.join(', '),
        );

        // --- observation window and dedup ----------------------------------
        await harness.observe();
        for (final entry in {
          'classic': (offlineOm, 'OM'),
          'PQ': (offlinePq, 'PQ'),
        }.entries) {
          final (markerValue, track) = entry.value;
          harness.pass(
            'final delivery paths for offline ${entry.key} at ${b.label}',
            'liveDecrypted=${liveSawDecryptedLive(b.inbound, markerValue, track)} '
                'archiveDecrypted=${liveSawDecryptedCatchUp(b.inbound, markerValue, track)} '
                'firstPath=${liveFirstDecryptedPath(b.inbound, markerValue, track)} '
                '${liveArchiveShape(bNewEvents)}',
          );
        }
        await harness.verifyStableCopies(
          [a, b],
          expectedTracks,
          label: 'two-party classic+PQ',
        );
        await harness.verifyStableCopies(
          [bArchive],
          archiveTracks,
          label: 'archive-only classic+PQ',
        );
      } on LiveAbort {
        // The failed check is already recorded.
      } catch (error, stack) {
        harness.recordUnexpected(error, stack);
      } finally {
        await harness.dispose();
      }
      harness.verify();
    },
    skip: config.optedIn ? null : true,
    timeout: const Timeout(Duration(minutes: 14)),
  );
}

String describeMarkerEvents(Iterable<LiveInbound> events, String marker) {
  final matches = liveInboundForMarker(events, marker);
  if (matches.isEmpty) return 'no inbound event observed';
  return matches.map(describeLiveInbound).join('; ');
}
