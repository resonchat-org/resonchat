// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Pure local checks for the live XMPP suite: opt-in gating, account/domain
// validation, marker generation and the evidence rules used by the real
// scenarios. No credentials, sockets or Flutter bindings are involved.

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../xmpp_live_plan.dart';

Map<String, String> _validEnv({
  String domain = 'resonchat.test',
  String password = 'fixture-password-not-real',
  String? two = 'test11,test12',
  String? group =
      'test11,test12,test13,test14,test15,test16,test17,test18,test19,test20',
}) => {
  liveOptInEnv: '1',
  liveDomainEnv: domain,
  livePasswordEnv: password,
  liveTwoAccountsEnv: ?two,
  liveGroupAccountsEnv: ?group,
  liveStateEnv: '/tmp/resonchat-xmpp-live-fixture',
  liveRunIdEnv: 'fixture-run',
};

Map<String, dynamic> _loadFixture(String name) {
  final candidates = [
    File('integration_test/xmpp_live/fixtures/$name'),
    File('app/integration_test/xmpp_live/fixtures/$name'),
  ];
  for (final file in candidates) {
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
  }
  throw StateError('fixture $name not found from ${Directory.current.path}');
}

Map<String, List<LiveRow>> _rowsFromFixture(Map<String, dynamic> fixture) => {
  for (final entry
      in (fixture['rowsByAccount'] as Map<String, dynamic>).entries)
    entry.key: [
      for (final raw in (entry.value as List<dynamic>))
        LiveRow(
          account: entry.key,
          chat: raw['chat'] as String,
          body: raw['body'] as String,
          sender: raw['sender'] as String,
          encMode: raw['encMode'] as String,
          incoming: raw['incoming'] as bool,
          mucRoute: (raw['mucRoute'] as String?) ?? '',
          roomStanzaId: (raw['roomStanzaId'] as String?) ?? '',
          privateNick: (raw['privateNick'] as String?) ?? '',
        ),
    ],
};

List<LiveInbound> _inboundFromFixture(
  Map<String, dynamic> fixture,
  String account,
) => [
  for (final raw in (fixture['inbound'] as List<dynamic>))
    if ((raw['account'] as String) == account)
      LiveInbound(
        account: account,
        from: raw['from'] as String,
        body: raw['body'] as String,
        type: raw['type'] as String?,
        fromArchive: raw['fromArchive'] as bool,
        catchUp: raw['catchUp'] as bool,
        archivePurpose: raw['archivePurpose'] as String?,
        track: raw['track'] as String,
        decryptionFailed: raw['decryptionFailed'] as bool,
        carbon: raw['carbon'] as bool,
      ),
];

void main() {
  group('explicit opt-in gating', () {
    test('an empty environment is a skip, never a silent pass', () {
      final config = LiveRunConfig.fromEnvironment(const {});
      expect(config.optedIn, isFalse);
      expect(config.ready, isFalse);
      expect(config.skipReason, isNotNull);
      expect(config.skipReason, contains(liveOptInEnv));
      expect(config.problem, isNull);
      expect(config.password, isNull);
      expect(config.twoPartyAccounts, isEmpty);
      expect(config.groupAccounts, isEmpty);
    });

    test('a value other than 1 does not opt in', () {
      final config = LiveRunConfig.fromEnvironment({
        liveOptInEnv: 'true',
        liveDomainEnv: 'resonchat.test',
        livePasswordEnv: 'x',
      });
      expect(config.optedIn, isFalse);
      expect(config.ready, isFalse);
      expect(config.skipReason, isNotNull);
    });

    test('opt-in alone fails with the missing variables named', () {
      final config = LiveRunConfig.fromEnvironment({liveOptInEnv: '1'});
      expect(config.optedIn, isTrue);
      expect(config.skipReason, isNull);
      expect(config.ready, isFalse);
      expect(config.problem, contains(liveDomainEnv));
      expect(config.problem, contains(livePasswordEnv));
      expect(config.problem, contains(liveTwoAccountsEnv));
      expect(config.problem, contains(liveGroupAccountsEnv));
      expect(config.problem, contains(liveStateEnv));
    });

    test('a valid loopback test environment is ready', () {
      final config = LiveRunConfig.fromEnvironment(_validEnv());
      expect(config.optedIn, isTrue);
      expect(config.ready, isTrue, reason: config.problem);
      expect(config.problem, isNull);
      expect(config.domain, 'resonchat.test');
      expect(config.twoPartyAccounts, ['test11', 'test12']);
      expect(config.groupAccounts, hasLength(10));
      expect(config.jidFor('test11'), 'test11@resonchat.test');
      expect(config.runId, 'fixture-run');
      expect(config.timeout, const Duration(seconds: 90));
      expect(config.observation, const Duration(seconds: 10));
    });

    test('the password never appears in the description', () {
      const secret = 'fixture-password-not-real';
      final config = LiveRunConfig.fromEnvironment(_validEnv(password: secret));
      expect(config.password, secret);
      expect(config.toString(), contains('<redacted>'));
      expect(config.toString(), isNot(contains(secret)));
      expect(config.problem, isNull);
    });

    test('remote endpoints require the second opt-in', () {
      final blocked = LiveRunConfig.fromEnvironment(
        _validEnv(domain: 'chat.example.org'),
      );
      expect(blocked.ready, isFalse);
      expect(blocked.problem, contains(liveAllowRemoteEnv));
      final allowed = LiveRunConfig.fromEnvironment({
        ..._validEnv(domain: 'chat.example.org'),
        liveAllowRemoteEnv: '1',
      });
      expect(allowed.ready, isTrue, reason: allowed.problem);
    });

    test('malformed domains are rejected', () {
      for (final domain in [
        '',
        'bad domain',
        'user@chat.test',
        'a..b',
        'x/y',
      ]) {
        final config = LiveRunConfig.fromEnvironment(_validEnv(domain: domain));
        expect(config.ready, isFalse, reason: domain);
        expect(config.problem, isNotNull, reason: domain);
      }
    });

    test('account lists are validated for count, uniqueness and admin', () {
      expect(
        LiveRunConfig.fromEnvironment(_validEnv(two: 'test11')).ready,
        isFalse,
      );
      expect(
        LiveRunConfig.fromEnvironment(_validEnv(two: 'test11,test11')).ready,
        isFalse,
      );
      expect(
        LiveRunConfig.fromEnvironment(_validEnv(two: 'test11,admin')).ready,
        isFalse,
      );
      expect(
        LiveRunConfig.fromEnvironment(
          _validEnv(
            group: 'test11,test12,test13,test14,test15,test16,test17,test18,test19',
          ),
        ).ready,
        isFalse,
      );
      expect(
        LiveRunConfig.fromEnvironment(
          _validEnv(two: 'test11@resonchat.test,test12'),
        ).ready,
        isFalse,
      );
    });

    test('timeouts and observation windows are bounded', () {
      for (final timeout in ['9', '301', 'abc']) {
        expect(
          LiveRunConfig.fromEnvironment({
            ..._validEnv(),
            liveTimeoutEnv: timeout,
          }).ready,
          isFalse,
          reason: timeout,
        );
      }
      for (final observe in ['0', '61']) {
        expect(
          LiveRunConfig.fromEnvironment({
            ..._validEnv(),
            liveObservationEnv: observe,
          }).ready,
          isFalse,
          reason: observe,
        );
      }
      final tuned = LiveRunConfig.fromEnvironment({
        ..._validEnv(),
        liveTimeoutEnv: '45',
        liveObservationEnv: '3',
      });
      expect(tuned.ready, isTrue, reason: tuned.problem);
      expect(tuned.timeout, const Duration(seconds: 45));
      expect(tuned.observation, const Duration(seconds: 3));
    });
  });

  group('markers and room labels', () {
    test('markers are deterministic, ASCII and distinct per kind', () {
      final warm = liveMarker(runId: 'run-1', kind: 'warm-om');
      expect(warm, 'xmpp-live:run-1:warm-om:1');
      expect(warm, liveMarker(runId: 'run-1', kind: 'warm-om'));
      expect(warm, isNot(liveMarker(runId: 'run-1', kind: 'warm-pq')));
      expect(
        liveMarker(runId: 'run-1', kind: 'warm-om', index: 2),
        isNot(warm),
      );
      expect(
        liveMarker(runId: 'bad run/id', kind: 'x y'),
        'xmpp-live:bad-run-id:x-y:1',
      );
      expect(liveMarker(runId: 'run-1', kind: '!!!'), contains(':msg:1'));
      expect(liveRoomTitle('run 1'), 'xmpp-live-run-1');
    });
  });

  group('wire protection labels', () {
    test('successful and failed tokens stay distinct', () {
      expect(classifyEncMode('NO'), 'NO');
      expect(classifyEncMode('OM:verified'), 'OM');
      expect(classifyEncMode('OM:blind'), 'OM');
      expect(classifyEncMode('PQ:verified'), 'PQ');
      expect(classifyEncMode('error'), 'error');
      expect(classifyEncMode('error:OM'), 'error');
      expect(classifyEncMode('error:PQ'), 'error');
      expect(classifyEncMode('garbage'), 'unknown');
      expect(trackMatches('PQ:blind', 'PQ'), isTrue);
      expect(trackMatches('error:PQ', 'PQ'), isFalse);
      expect(trackMatches('OM:verified', 'PQ'), isFalse);
    });

    test('a failed row is never counted as decrypted', () {
      const failed = LiveRow(
        account: 'test12',
        chat: 'test11@resonchat.test',
        body: 'marker',
        sender: 'test11@resonchat.test',
        encMode: 'error:PQ',
        incoming: true,
      );
      expect(failed.decryptionFailed, isTrue);
      expect(failed.track, 'error');
      expect(trackMatches(failed.encMode, 'PQ'), isFalse);
    });
  });

  group('two-party fixture', () {
    final fixture = _loadFixture('two_party_fixture.json');
    final markers = (fixture['markers'] as Map<String, dynamic>)
        .cast<String, String>();
    final rowsByAccount = _rowsFromFixture(fixture);
    final rows = [for (final list in rowsByAccount.values) ...list];

    test('each expected marker is stored exactly once on both ends', () {
      for (final account in ['test11', 'test12']) {
        expect(
          liveSingleCopyViolations(liveRowsOf(rows, account), markers.values),
          isEmpty,
          reason: account,
        );
      }
      for (final marker in markers.values) {
        expect(liveMarkerCountsByAccount(rowsByAccount, marker), {
          'test11': 1,
          'test12': 1,
        });
      }
    });

    test('a redelivered copy is detected', () {
      final onB = liveRowsOf(rows, 'test12');
      final duplicated = [
        ...onB,
        ...onB.where((row) => row.body == markers['offlineOm'] && row.incoming),
      ];
      expect(
        liveSingleCopyViolations(duplicated, markers.values),
        contains('${markers['offlineOm']}=2'),
      );
    });

    test('classic and PQ rows keep their own tracks', () {
      final onB = liveRowsOf(rows, 'test12');
      for (final entry in {
        'warmOm': 'OM',
        'warmPq': 'PQ',
        'offlineOm': 'OM',
        'offlinePq': 'PQ',
      }.entries) {
        final row = liveRowsForMarker(onB, markers[entry.key]!).single;
        expect(trackMatches(row.encMode, entry.value), isTrue);
        expect(row.incoming, isTrue);
      }
      final onA = liveRowsOf(rows, 'test11');
      for (final entry in {
        'warmOm': 'OM',
        'warmPq': 'PQ',
        'offlineOm': 'OM',
        'offlinePq': 'PQ',
      }.entries) {
        final row = liveRowsForMarker(onA, markers[entry.key]!).single;
        expect(trackMatches(row.encMode, entry.value), isTrue);
        expect(row.incoming, isFalse);
      }
    });

    test('warm-up was live; offline markers were recovered by catch-up', () {
      final events = _inboundFromFixture(fixture, 'test12');
      expect(liveSawLiveDelivery(events, markers['warmOm']!), isTrue);
      expect(liveSawCatchUp(events, markers['warmOm']!), isTrue);
      expect(liveSawLiveDelivery(events, markers['offlineOm']!), isFalse);
      expect(liveSawCatchUp(events, markers['offlineOm']!), isTrue);
      expect(liveSawCatchUp(events, markers['offlinePq']!), isTrue);
      expect(liveOpenedAs(events, markers['offlineOm']!, 'OM'), isTrue);
      expect(liveOpenedAs(events, markers['offlinePq']!, 'PQ'), isTrue);
      expect(liveOpenedAs(events, markers['offlinePq']!, 'OM'), isFalse);
    });

    test(
      'archive query events only count after the body opens on the track',
      () {
        final marker = markers['offlineOm']!;
        final failed = LiveInbound(
          account: 'test12',
          from: 'test11@resonchat.test/phone',
          body: '',
          type: 'chat',
          fromArchive: true,
          catchUp: true,
          archivePurpose: 'accountCatchUp',
          track: 'OM',
          decryptionFailed: true,
          carbon: false,
        );
        final opened = LiveInbound(
          account: 'test12',
          from: 'test11@resonchat.test/phone',
          body: marker,
          type: 'chat',
          fromArchive: true,
          catchUp: true,
          archivePurpose: 'accountCatchUp',
          track: 'OM',
          decryptionFailed: false,
          carbon: false,
        );
        expect(liveSawCatchUp([failed], marker), isFalse);
        expect(liveSawDecryptedCatchUp([failed], marker, 'OM'), isFalse);
        expect(liveOpenedAs([failed], marker, 'OM'), isFalse);
        expect(liveSawDecryptedCatchUp([opened], marker, 'OM'), isTrue);
        expect(liveSawDecryptedLive([opened], marker, 'OM'), isFalse);
        expect(
          liveFirstDecryptedPath([failed, opened], marker, 'OM'),
          'archive',
        );
        final shape = liveArchiveShape([failed, opened]);
        expect(shape, contains('events=2'));
        expect(shape, contains('failed=1'));
        expect(shape, contains('body=1'));
        expect(shape, isNot(contains(marker)));
      },
    );

    test(
      'live and archive decryption of one marker are reported separately',
      () {
        final marker = markers['offlinePq']!;
        final live = LiveInbound(
          account: 'test12',
          from: 'test11@resonchat.test/phone',
          body: marker,
          type: 'chat',
          fromArchive: false,
          catchUp: false,
          archivePurpose: null,
          track: 'PQ',
          decryptionFailed: false,
          carbon: false,
        );
        final archive = LiveInbound(
          account: 'test12',
          from: 'test11@resonchat.test/phone',
          body: marker,
          type: 'chat',
          fromArchive: true,
          catchUp: true,
          archivePurpose: 'accountCatchUp',
          track: 'PQ',
          decryptionFailed: false,
          carbon: false,
        );
        expect(liveSawDecryptedLive([live, archive], marker, 'PQ'), isTrue);
        expect(liveSawDecryptedCatchUp([live, archive], marker, 'PQ'), isTrue);
        expect(liveFirstDecryptedPath([live, archive], marker, 'PQ'), 'live');
        expect(
          liveFirstDecryptedPath([archive, live], marker, 'PQ'),
          'archive',
        );
        expect(liveSawDecryptedCatchUp([live], marker, 'PQ'), isFalse);
        expect(liveSawDecryptedLive([archive], marker, 'PQ'), isFalse);
      },
    );
  });

  group('ten-person group fixture', () {
    final fixture = _loadFixture('group_fixture.json');
    final markers = (fixture['markers'] as Map<String, dynamic>)
        .cast<String, String>();
    final members = (fixture['members'] as List<dynamic>).cast<String>();
    final offline = (fixture['offline'] as List<dynamic>).cast<String>();
    final rowsByAccount = _rowsFromFixture(fixture);
    final rows = [for (final list in rowsByAccount.values) ...list];

    test('all ten members hold each public message exactly once', () {
      expect(members, hasLength(groupAccountCount));
      for (final marker in [
        markers['groupOnline']!,
        markers['groupOffline']!,
      ]) {
        final counts = liveMarkerCountsByAccount(rowsByAccount, marker);
        for (final member in members) {
          expect(counts[member], 1, reason: '$member $marker');
        }
      }
    });

    test('private messages and replies exist only on the two endpoints', () {
      for (final key in ['pm', 'pmReply']) {
        final marker = markers[key]!;
        expect(
          liveIsolationViolations(rowsByAccount, marker, {'test11', 'test12'}),
          isEmpty,
          reason: key,
        );
        final counts = liveMarkerCountsByAccount(rowsByAccount, marker);
        for (final member in members) {
          expect(
            counts[member],
            member == 'test11' || member == 'test12' ? 1 : 0,
          );
        }
      }
    });

    test('a bystander copy is caught as an isolation violation', () {
      final leaked = {
        ...rowsByAccount,
        'test13': [
          ...rowsByAccount['test13']!,
          LiveRow(
            account: 'test13',
            chat: 'fixture-room@conference.resonchat.test',
            body: markers['pm']!,
            sender: 'fixture-room@conference.resonchat.test/test11',
            encMode: 'NO',
            incoming: true,
            mucRoute: 'private',
            privateNick: 'test11',
          ),
        ],
      };
      expect(
        liveIsolationViolations(leaked, markers['pm']!, {'test11', 'test12'}),
        ['test13'],
      );
    });

    test(
      'offline members saw the missed message only through room catch-up',
      () {
        final online = members.where((m) => !offline.contains(m)).toList();
        for (final member in members) {
          final events = _inboundFromFixture(fixture, member);
          if (offline.contains(member)) {
            expect(
              liveSawCatchUp(events, markers['groupOffline']!),
              isTrue,
              reason: member,
            );
            expect(
              liveSawCatchUp(events, markers['groupOnline']!),
              isTrue,
              reason: member,
            );
          }
        }
        for (final member in online) {
          final events = _inboundFromFixture(fixture, member);
          expect(
            liveSawCatchUp(events, markers['groupOffline']!),
            isFalse,
            reason: member,
          );
        }
      },
    );

    test('PM rows keep the public route and private target apart', () {
      final pm = liveRowsForMarker(rows, markers['pm']!);
      expect(pm, hasLength(2));
      expect(pm.every((row) => row.mucRoute != 'groupchat'), isTrue);
      expect(pm.map((row) => row.privateNick).toList()..sort(), [
        'test11',
        'test12',
      ]);
      final public = liveRowsForMarker(rows, markers['groupOnline']!);
      expect(public.every((row) => row.mucRoute == 'groupchat'), isTrue);
    });
  });
}
