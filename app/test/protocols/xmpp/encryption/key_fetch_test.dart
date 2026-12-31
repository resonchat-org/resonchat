// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

void main() {
  const owner = 'peer@example.org';
  test('fetch failures remain scoped to the track, owner and device', () {
    var now = DateTime.utc(2026);
    final cache = KeyFailures(now: () => now);
    cache.record(Track.omemo, owner, null, KeyIssue.missing, 'empty');
    cache.record(Track.pqOmemo, owner, 3, KeyIssue.temporary, 'timeout');
    cache.record(Track.pqOmemo, owner, 4, KeyIssue.restricted, 'forbidden');
    expect(cache.get(Track.pqOmemo, owner), isNull);
    expect(cache.get(Track.pqOmemo, owner, 3), KeyIssue.temporary);
    now = now.add(const Duration(minutes: 1));
    expect(cache.get(Track.pqOmemo, owner, 3), isNull);
    expect(cache.get(Track.pqOmemo, owner, 4), KeyIssue.restricted);
    final generation = cache.generation(owner);
    cache.clear(owner, track: Track.pqOmemo);
    cache.record(
      Track.pqOmemo,
      owner,
      4,
      KeyIssue.security,
      'late',
      started: generation,
    );
    expect(cache.get(Track.pqOmemo, owner, 4), isNull);
    expect(cache.get(Track.omemo, owner), KeyIssue.missing);
    now = now.add(const Duration(days: 1));
    expect(cache.get(Track.omemo, owner), isNull);
  });

  test('explicit sends retry temporary and restricted results only', () {
    final cache = KeyFailures();
    for (final issue in KeyIssue.values) {
      cache.record(Track.omemo, owner, issue.index, issue, 'fixture');
    }
    cache.retryForSend(owner, track: Track.omemo);
    expect(
      cache.forOwners(Track.omemo, {owner}).values,
      unorderedEquals([KeyIssue.missing, KeyIssue.security]),
    );
  });

  test('expired restrictions no longer invalidate device snapshots', () {
    var now = DateTime.utc(2026);
    final cache = KeyFailures(now: () => now);
    cache.record(Track.omemo, owner, 3, KeyIssue.restricted, 'forbidden');
    cache.record(Track.omemo, owner, null, KeyIssue.missing, 'empty');
    expect(cache.restricted(owner), isTrue);
    now = now.add(const Duration(hours: 1));
    expect(cache.restricted(owner), isFalse);
    expect(cache.forOwners(Track.omemo, {owner}), {
      (jid: owner, device: null): KeyIssue.missing,
    });
  });

  test('distinct PEP conditions map to the four user-facing states', () {
    expect(pubSubIssue(NotAuthorizedError()), KeyIssue.restricted);
    expect(pubSubIssue(ForbiddenError()), KeyIssue.restricted);
    expect(pubSubIssue(NodeNotFoundError()), KeyIssue.missing);
    expect(pubSubIssue(MalformedResponseError()), KeyIssue.temporary);
    expect(pubSubIssue(PubSubServiceUnavailableError()), KeyIssue.temporary);
  });

  test('failure reason and actual device changes expire a remembered skip', () {
    Set<String> tokens(Set<int> devices, KeyIssue issue) =>
        issueTokens({(jid: owner, device: 42): issue}, {owner: devices});
    final original = tokens({1, 2}, KeyIssue.temporary);
    expect(tokens({2, 1}, KeyIssue.temporary), original);
    expect(tokens({2, 1}, KeyIssue.security), isEmpty);
    expect(tokens({1, 3}, KeyIssue.temporary), isNot(original));
  });
}
