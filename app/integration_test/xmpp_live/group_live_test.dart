// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Live ten-person MUC scenario against an explicitly authorized test server.
//
// Ten independent test accounts join one private, non-anonymous room created
// for this run. The room's public traffic is plaintext on purpose: group
// encryption is not required here and is not claimed. The scenario verifies:
//   * every online member stores a public room message exactly once;
//   * three members go offline, the rest receive another message live, and
//     the offline members recover it exactly once through the room archive
//     after reconnecting (the earlier message is deduplicated on replay);
//   * a room private message and its reply reach only the two endpoints, with
//     no copy on any of the other eight members.
// Only the room and bookmarks created by this run are cleaned up.
//
// Opt-in and all configuration come from the environment; see README.md.
// Without RESONCHAT_XMPP_LIVE=1 this test is skipped and touches no network.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:resonchat/persistence/account/account_database.dart'
    show publicRoomRoute;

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
    'ten-person room: online once, offline catch-up, private routing',
    (tester) async {
      expect(
        config.optedIn,
        isTrue,
        reason: 'live opt-in handshake did not reach the test body',
      );
      expect(config.problem, isNull, reason: config.problem);

      // ignore: avoid_print
      print('[xmpp-live] ten-person run=${config.runId} $config');

      final harness = await LiveHarness.start(config);
      final opened = <LiveClient>[];
      LiveClient? owner;
      String? room;
      try {
        final accounts = config.groupAccounts;
        expect(
          accounts,
          hasLength(groupAccountCount),
          reason: 'ten distinct test accounts are required',
        );
        for (final account in accounts) {
          opened.add(await harness.openClient(account));
        }
        final clients = opened;
        final ownerClient = clients.first;
        owner = ownerClient;

        // --- connect all ten independent accounts --------------------------
        await Future.wait([
          for (final client in clients) harness.connectClient(client),
        ]);
        harness.check(
          'ten distinct test accounts are connected',
          clients.map((client) => client.jid).toSet().length ==
              groupAccountCount,
          clients.map((client) => client.jid).join(', '),
        );

        // --- dedicated room created and joined by all ten ------------------
        final title = liveRoomTitle(config.runId);
        final createdRoom = await harness.createPrivateRoom(
          owner: ownerClient,
          members: clients,
          title: title,
        );
        room = createdRoom;
        await Future.wait([
          for (final client in clients.skip(1))
            harness.acceptRoomInvite(client, createdRoom, client.nick),
        ]);
        final allNicks = {for (final client in clients) client.nick};
        for (final client in clients) {
          await harness.waitForRoomMembers(
            client,
            createdRoom,
            onlineCount: groupAccountCount,
            presentNicks: allNicks,
          );
        }
        for (final client in clients) {
          final chat = await client.db.conversationsDao.getChat(createdRoom);
          harness.check(
            '${client.account} stored the room as private non-anonymous',
            chat != null && chat.isGroup && chat.mucPrivateNonAnonymous,
            'isGroup=${chat?.isGroup} '
                'privateNonAnonymous=${chat?.mucPrivateNonAnonymous}',
          );
        }

        String marker(String kind) =>
            liveMarker(runId: config.runId, kind: kind);
        final onlineMessage = marker('group-online');
        final offlineMessage = marker('group-offline');
        final privateMessage = marker('pm');
        final privateReply = marker('pm-reply');

        // --- online message: every member stores it exactly once -----------
        await harness.sendGroup(
          ownerClient,
          createdRoom,
          onlineMessage,
          label: 'online public room message',
        );
        await harness.waitForMarkers(clients, [
          onlineMessage,
        ], label: 'online public room message');
        for (final client in clients) {
          final rows = await harness.allRows(client);
          final matches = liveRowsForMarker(rows, onlineMessage);
          final row = matches.length == 1 ? matches.single : null;
          final expectIncoming = client != ownerClient;
          harness.check(
            '${client.account} stored the online room message exactly once',
            row != null,
            'count=${matches.length}',
          );
          harness.check(
            '${client.account} online room message is a public plaintext row',
            row != null &&
                row.incoming == expectIncoming &&
                row.mucRoute == publicRoomRoute &&
                row.privateNick.isEmpty &&
                trackMatches(row.encMode, 'NO'),
            row == null ? 'missing' : describeLiveRow(row),
          );
        }
        await harness.observe();
        for (final client in clients) {
          final rows = await harness.allRows(client);
          harness.check(
            '${client.account} online room message still exactly once after observation window',
            liveRowCount(rows, onlineMessage) == 1,
            'count=${liveRowCount(rows, onlineMessage)}',
          );
        }

        // --- three members go offline, the others receive live --------------
        final offlineClients = clients.sublist(2, 5); // test13, test14, test15
        final offlineSet = offlineClients.toSet();
        final onlineClients = [
          for (final client in clients)
            if (!offlineSet.contains(client)) client,
        ];
        final onlineNicks = {for (final client in onlineClients) client.nick};
        final offlineNicks = {for (final client in offlineClients) client.nick};
        for (final client in offlineClients) {
          await harness.disconnectClient(client);
        }
        for (final client in onlineClients) {
          await harness.waitForRoomMembers(
            client,
            createdRoom,
            onlineCount: onlineClients.length,
            presentNicks: onlineNicks,
            absentNicks: offlineNicks,
          );
        }

        await harness.sendGroup(
          ownerClient,
          createdRoom,
          offlineMessage,
          label: 'public room message with three members offline',
        );
        await harness.waitForMarkers(onlineClients, [
          offlineMessage,
        ], label: 'public room message with three members offline');
        for (final client in offlineClients) {
          final rows = await harness.allRows(client);
          harness.check(
            '${client.account} held no copy of the missed message while offline',
            liveRowCount(rows, offlineMessage) == 0,
            'count=${liveRowCount(rows, offlineMessage)}',
          );
        }
        for (final client in onlineClients) {
          final rows = await harness.allRows(client);
          harness.check(
            '${client.account} stored the missed message exactly once while online',
            liveRowCount(rows, offlineMessage) == 1,
            'count=${liveRowCount(rows, offlineMessage)}',
          );
          if (client != ownerClient) {
            harness.check(
              '${client.account} received the missed message live, not from archive',
              liveSawLiveDelivery(client.inbound, offlineMessage) &&
                  !liveSawCatchUp(client.inbound, offlineMessage),
              'live=${liveSawLiveDelivery(client.inbound, offlineMessage)} '
                  'catchUp=${liveSawCatchUp(client.inbound, offlineMessage)}',
            );
          }
        }

        // --- offline members reconnect and recover through room archive -----
        for (final client in offlineClients) {
          await harness.connectClient(client, action: 'reconnected');
        }
        for (final client in clients) {
          await harness.waitForRoomMembers(
            client,
            createdRoom,
            onlineCount: groupAccountCount,
            presentNicks: allNicks,
          );
        }
        await harness.waitForMarkers(offlineClients, [
          offlineMessage,
        ], label: 'missed room message recovered after reconnect');
        for (final client in offlineClients) {
          harness.check(
            '${client.account} recovered the missed message through room archive catch-up',
            liveSawCatchUp(client.inbound, offlineMessage),
            describeMarkerEvents(client.inbound, offlineMessage),
          );
          harness.check(
            '${client.account} replayed the earlier message through room archive without a new row',
            liveSawCatchUp(client.inbound, onlineMessage),
            'archive=${liveInboundForMarker(client.inbound, onlineMessage).length}',
          );
        }

        // --- public dedup after replay and a bounded observation window -----
        await harness.observe();
        await harness.verifyStableCopies(clients, {
          onlineMessage: 'NO',
          offlineMessage: 'NO',
        }, label: 'public group messages');

        // --- room private message and its reply: target-only routing --------
        final pmSender = ownerClient;
        final pmTarget = clients[1];
        final bystanders = [
          for (final client in clients)
            if (client != pmSender && client != pmTarget) client,
        ];
        final recipient = await harness.resolvePrivateRecipient(
          pmSender,
          createdRoom,
          pmTarget.nick,
        );
        harness.check(
          'private recipient resolves to the target real identity',
          recipient.room == createdRoom &&
              recipient.nick == pmTarget.nick &&
              recipient.identity.isNotEmpty,
          'nick=${recipient.nick} identity=${recipient.identity}',
        );

        await harness.sendGroup(
          pmSender,
          createdRoom,
          privateMessage,
          label: 'room private message',
          recipient: recipient,
        );
        await harness.waitForMarkers(
          [pmTarget],
          [privateMessage],
          label: 'room private message',
        );
        final targetPmRows = liveRowsForMarker(
          await harness.allRows(pmTarget),
          privateMessage,
        );
        final targetPm = targetPmRows.length == 1 ? targetPmRows.single : null;
        harness.check(
          'the private message target received exactly one copy',
          targetPm != null,
          'count=${targetPmRows.length}',
        );
        if (targetPm == null) throw LiveAbort('private message target row');
        harness.check(
          'target sees the private message as incoming from the sender in the room',
          targetPm.incoming &&
              targetPm.sender == '$createdRoom/${pmSender.nick}' &&
              targetPm.privateNick == pmSender.nick &&
              targetPm.mucRoute.isNotEmpty &&
              targetPm.mucRoute != publicRoomRoute &&
              trackMatches(targetPm.encMode, 'NO'),
          describeLiveRow(targetPm),
        );
        final senderPmRows = liveRowsForMarker(
          await harness.allRows(pmSender),
          privateMessage,
        );
        final senderPm = senderPmRows.length == 1 ? senderPmRows.single : null;
        harness.check(
          'sender stored the private message as its own private row',
          senderPm != null &&
              !senderPm.incoming &&
              senderPm.privateNick == pmTarget.nick &&
              senderPm.mucRoute.isNotEmpty &&
              senderPm.mucRoute != publicRoomRoute &&
              trackMatches(senderPm.encMode, 'NO') &&
              senderPm.stanzaId == targetPm.stanzaId,
          senderPm == null ? 'missing' : describeLiveRow(senderPm),
        );
        for (final client in bystanders) {
          final rows = await harness.allRows(client);
          harness.check(
            '${client.account} has no copy of the private message',
            liveRowCount(rows, privateMessage) == 0,
            'count=${liveRowCount(rows, privateMessage)}',
          );
        }

        await harness.sendGroup(
          pmTarget,
          createdRoom,
          privateReply,
          label: 'room private reply',
          reply: (
            id: targetPm.stanzaId,
            body: privateMessage,
            author: pmSender.nick,
          ),
        );
        await harness.waitForMarkers(
          [pmSender],
          [privateReply],
          label: 'room private reply',
        );
        final replyAtSenderRows = liveRowsForMarker(
          await harness.allRows(pmSender),
          privateReply,
        );
        final replyAtSender = replyAtSenderRows.length == 1
            ? replyAtSenderRows.single
            : null;
        harness.check(
          'the private reply reached the original sender as one incoming private row',
          replyAtSender != null &&
              replyAtSender.incoming &&
              replyAtSender.sender == '$createdRoom/${pmTarget.nick}' &&
              replyAtSender.privateNick == pmTarget.nick &&
              replyAtSender.replyTo == targetPm.stanzaId &&
              replyAtSender.mucRoute.isNotEmpty &&
              replyAtSender.mucRoute != publicRoomRoute &&
              trackMatches(replyAtSender.encMode, 'NO'),
          replyAtSender == null
              ? 'count=${replyAtSenderRows.length}'
              : describeLiveRow(replyAtSender),
        );
        final replyAtTargetRows = liveRowsForMarker(
          await harness.allRows(pmTarget),
          privateReply,
        );
        final replyAtTarget = replyAtTargetRows.length == 1
            ? replyAtTargetRows.single
            : null;
        harness.check(
          'the replier stored the reply as outgoing, addressed to the original sender',
          replyAtTarget != null &&
              !replyAtTarget.incoming &&
              replyAtTarget.privateNick == pmSender.nick &&
              replyAtTarget.replyTo == targetPm.stanzaId &&
              replyAtTarget.mucRoute.isNotEmpty &&
              replyAtTarget.mucRoute != publicRoomRoute,
          replyAtTarget == null ? 'missing' : describeLiveRow(replyAtTarget),
        );

        // --- observation window: bystanders stay silent, public rows stable --
        await harness.observe();
        final rowsByAccount = <String, List<LiveRow>>{
          for (final client in clients)
            client.account: await harness.allRows(client),
        };
        for (final entry in {
          'private message': privateMessage,
          'private reply': privateReply,
        }.entries) {
          final violations = liveIsolationViolations(
            rowsByAccount,
            entry.value,
            {pmSender.account, pmTarget.account},
          );
          harness.check(
            '${entry.key} never reached any bystander',
            violations.isEmpty,
            violations.isEmpty
                ? 'only ${pmSender.account}/${pmTarget.account}'
                : 'leaked to $violations',
          );
          final counts = liveMarkerCountsByAccount(rowsByAccount, entry.value);
          final endpoints =
              counts[pmSender.account] == 1 && counts[pmTarget.account] == 1;
          final bystandersZero = bystanders.every(
            (client) => (counts[client.account] ?? 0) == 0,
          );
          harness.check(
            '${entry.key} is stored exactly once on its two endpoints after the observation window',
            endpoints && bystandersZero,
            '$counts',
          );
        }
        for (final client in clients) {
          final rows = rowsByAccount[client.account]!;
          final violations = liveSingleCopyViolations(rows, [
            onlineMessage,
            offlineMessage,
          ]);
          harness.check(
            '${client.account} public messages remain exactly once after private traffic',
            violations.isEmpty,
            violations.isEmpty ? '2 messages' : violations.join(', '),
          );
        }
      } on LiveAbort {
        // The failed check is already recorded.
      } catch (error, stack) {
        harness.recordUnexpected(error, stack);
      } finally {
        if (room != null && owner != null) {
          try {
            await harness.cleanupRoom(
              owner: owner,
              room: room,
              members: opened,
            );
          } catch (error, stack) {
            harness.recordUnexpected(error, stack);
          }
        }
        await harness.dispose();
      }
      harness.verify();
    },
    skip: config.optedIn ? null : true,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}

String describeMarkerEvents(Iterable<LiveInbound> events, String marker) {
  final matches = liveInboundForMarker(events, marker);
  if (matches.isEmpty) return 'no inbound event observed';
  return matches.map(describeLiveInbound).join('; ');
}
