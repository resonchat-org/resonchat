// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/roster/entity_time.dart';
import 'package:resonchat/protocols/xmpp/roster/presence_privacy.dart';

void main() {
  test('time offsets support fractional hours and reject malformed values', () {
    for (final m in [-720, -210, -30, 0, 345, 840]) {
      final duration = Duration(minutes: m);
      expect(parseOffset(formatOffset(duration)), duration);
    }
    expect(parseOffset('Z'), Duration.zero);
    for (final raw in ['14:00', '+14:01', '-03:60', '+8:30', '-99:00', null]) {
      expect(parseOffset(raw), isNull);
    }
  });
  test(
    'time lookup falls back to another resource and drops a late blocked reply',
    () async {
      const bare = 'peer@test';
      final sent = <String?>[];
      var active = true;
      final answer = Stanza.iq(
        type: 'result',
        children: [
          XMLNode.xmlns(
            tag: 'time',
            xmlns: entityTimeNamespace,
            children: [XMLNode(tag: 'tzo', text: '+05:45')],
          ),
        ],
      );
      final offset = await queryContactOffset(bare, ['$bare/a', '$bare/b'], (
        details,
      ) async {
        sent.add(details.stanza.to);
        return sent.length == 1 ? Stanza.iq(type: 'error') : answer;
      }, active: () => active);
      expect(sent, ['$bare/a', '$bare/b']);
      expect(offset, const Duration(hours: 5, minutes: 45));
      expect(
        await queryContactOffset(bare, [], (details) async {
          expect(details.stanza.to, bare);
          active = false;
          return answer;
        }, active: () => active),
        isNull,
      );
    },
  );

  test('unresponsive resources cannot trigger unlimited retries', () async {
    var attempts = 0;
    final offset = await queryContactOffset(
      'peer@test',
      List.generate(10, (i) => 'peer@test/$i'),
      (_) async {
        attempts++;
        throw TimeoutException('no response');
      },
      active: () => true,
    );
    expect(attempts, 3);
    expect(offset, isNull);
  });

  test('disabled status keeps capability and room presence extensions', () {
    final original = Stanza.presence(
      to: 'room@test/me',
      children: [
        for (final tag in ['status', 'show', 'idle', 'c', 'x'])
          XMLNode(tag: tag),
      ],
    );
    final filtered = withoutPresenceDetails(original);
    expect(filtered.children.map((n) => n.tag), ['c', 'x']);
    expect(filtered.to, original.to);
    expect(original.children, hasLength(5));
  });
  test(
    'queued time responses respect a later opt-out without blocking queries',
    () async {
      final manager = PresencePrivacyManager(
        () => false,
        () => true,
        (_) async => true,
      );
      for (final type in ['get', 'result']) {
        final stanza = Stanza.iq(
          type: type,
          children: [XMLNode.xmlns(tag: 'time', xmlns: entityTimeNamespace)],
        );
        final handler = manager.getOutgoingPreStanzaHandlers().singleWhere(
          (h) => h.matches(stanza),
        );
        final state = await handler.callback(
          stanza,
          StanzaHandlerData(false, false, stanza, TypedMap()),
        );
        expect(state.cancel, type == 'result');
      }
    },
  );
  test(
    'queued replies recheck the roster and the setting after lookup',
    () async {
      var enabled = true;
      var known = true;
      var disableDuringLookup = false;
      final manager = PresencePrivacyManager(() => enabled, () => true, (
        bare,
      ) async {
        expect(bare, 'peer@test');
        if (disableDuringLookup) enabled = false;
        return known;
      });
      final stanza = Stanza.iq(
        type: 'result',
        to: 'peer@test/mobile',
        children: [XMLNode.xmlns(tag: 'time', xmlns: entityTimeNamespace)],
      );
      final handler = manager.getOutgoingPreStanzaHandlers().singleWhere(
        (h) => h.matches(stanza),
      );
      Future<bool> cancelled() async => (await handler.callback(
        stanza,
        StanzaHandlerData(false, false, stanza, TypedMap()),
      )).cancel;
      expect(await cancelled(), isFalse);
      known = false;
      expect(await cancelled(), isTrue);
      known = true;
      disableDuringLookup = true;
      expect(await cancelled(), isTrue);
    },
  );

  test('time capability tracks the opt-in setting', () {
    var enabled = false;
    final manager = PresencePrivacyManager(
      () => enabled,
      () => true,
      (_) async => true,
    );
    expect(manager.getDiscoFeatures(), isEmpty);
    enabled = true;
    expect(manager.getDiscoFeatures(), [entityTimeNamespace]);
  });
}
