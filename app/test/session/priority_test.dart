// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/connection/priority.dart';

void main() {
  const jid = 'a@example.org';
  IgnoreEntry ignore(String id, {String? name, String? subscription}) =>
      IgnoreEntry.fromWire(id, name: name, subscription: subscription)!;
  PriorityEntry priority(String id, String? state) =>
      PriorityEntry.fromWire(id, subscription: state)!;

  test('publish keys canonicalize addresses and accept domain-only JIDs', () {
    for (final input in [jid, 'A@Example.ORG/phone/laptop', 'xmpp:$jid']) {
      expect(publishJidKey(input), jid, reason: input);
    }
    expect(publishJidKey('example.org'), 'example.org');
  });

  test('invalid addresses cannot create publish entries', () {
    for (final input in [
      '',
      '   ',
      '/',
      '@example.org',
      'a@',
      'a@b@c',
      'a@exa mple.org',
      '<$jid>',
      'a"@example.org',
    ]) {
      expect(IgnoreEntry.fromWire(input), isNull, reason: input);
      expect(PriorityEntry.fromWire(input), isNull, reason: input);
      expect(PriorityEntry.fromItemId(input), isNull, reason: input);
    }
  });

  test('unknown subscriptions are distinct from the none state', () {
    for (final state in SubscriptionState.values) {
      expect(SubscriptionState.fromWire(state.wire), state);
    }
    for (final raw in [null, '  ', 'pending']) {
      expect(SubscriptionState.fromWire(raw), isNull);
    }
  });

  test('malformed metadata invalidates only keys that depend on it', () {
    final entry = ignore(
      'A@Example.org/phone',
      name: '  ',
      subscription: 'pending',
    );
    expect(entry.itemId, jid);
    expect(entry.displayName, isNull);
    expect(entry.subscription, isNull);
    expect(PriorityEntry.fromWire(jid, subscription: 'pending'), isNull);
  });

  test('priority IDs encode an optional subscription after the last slash', () {
    for (final state in [null, ...SubscriptionState.values]) {
      final id = state == null ? jid : '$jid/${state.wire}';
      final entry = PriorityEntry.fromItemId(id)!;
      expect(entry.itemId, id);
      expect(entry.subscription, state);
    }
    expect(PriorityEntry.fromItemId('$jid/phone/both')!.itemId, '$jid/both');
  });

  test(
    'priority membership persists while promotion depends on subscription',
    () {
      final lists = PublishLists(
        ignore: const [],
        priorities: [
          priority(jid, 'none'),
          priority(jid, 'both'),
          priority('all@example.org', null),
        ],
        complete: true,
      );
      expect(bucketFor(lists, jid), PublishBucket.priority);
      for (final state in [null, ...SubscriptionState.values]) {
        final matches =
            state == SubscriptionState.none || state == SubscriptionState.both;
        expect(
          rosterViewFor(lists, jid, subscription: state),
          matches ? RosterView.listedFirst : RosterView.listed,
          reason: '$state',
        );
        expect(
          rosterViewFor(lists, 'all@example.org', subscription: state),
          RosterView.listedFirst,
          reason: '$state',
        );
      }
    },
  );

  test(
    'ignore overrides matching priorities across case and resource changes',
    () {
      final lists = PublishLists(
        ignore: [ignore(jid, subscription: 'none')],
        priorities: [priority(jid, 'both')],
        complete: true,
      );
      const peer = 'A@EXAMPLE.ORG/phone';
      expect(bucketFor(lists, peer), PublishBucket.ignored);
      expect(
        rosterViewFor(lists, peer, subscription: SubscriptionState.both),
        RosterView.hidden,
      );
      for (final other in ['friend@example.org', 'not a jid']) {
        expect(bucketFor(lists, other), PublishBucket.contact);
        expect(rosterViewFor(lists, other), RosterView.listed);
      }
    },
  );

  test('partial lists apply only the entries actually received', () {
    const empty = PublishLists.empty();
    const unread = PublishLists.unread();
    expect(empty.complete, isTrue);
    expect(unread.complete, isFalse);
    for (final lists in [empty, unread]) {
      expect(bucketFor(lists, jid), PublishBucket.contact);
      expect(rosterViewFor(lists, jid), RosterView.listed);
    }
    final partial = PublishLists(
      ignore: [ignore(jid)],
      priorities: const [],
      complete: false,
    );
    expect(rosterViewFor(partial, jid), RosterView.hidden);
  });

  test('ignore patch compares canonical IDs and skips unchanged entries', () {
    final patch = ignorePatch(
      desired: [
        ignore('A@Example.ORG/phone', name: 'new'),
        ignore('b@example.org'),
      ],
      published: [
        ignore(jid, name: 'old'),
        ignore('c@example.org'),
      ],
    );
    expect(patch.toAdd, {'b@example.org'});
    expect(patch.toRemove, {'c@example.org'});
    expect(patch.isRetractOnly, isFalse);
  });

  test('retract-only and idle patches are distinct', () {
    final removing = ignorePatch(desired: const [], published: [ignore(jid)]);
    expect(removing.toRemove, {jid});
    expect(removing.isRetractOnly, isTrue);
    final idle = ignorePatch(desired: [ignore(jid)], published: [ignore(jid)]);
    expect(idle.isEmpty, isTrue);
    expect(idle.isRetractOnly, isFalse);
  });

  test('a priority state change replaces the old item ID', () {
    final patch = priorityPatch(
      desired: [priority(jid, 'both')],
      published: [priority(jid, 'none')],
    );
    expect(patch.toAdd, {'$jid/both'});
    expect(patch.toRemove, {'$jid/none'});
  });

  test(
    'an unread list republishes distinct IDs without retracting anything',
    () {
      final patch = ignorePatch(
        desired: [
          ignore(jid),
          ignore('A@Example.org/laptop'),
          ignore('b@example.org'),
        ],
        published: null,
      );
      expect(patch.toAdd, {jid, 'b@example.org'});
      expect(patch.toRemove, isEmpty);
      expect(priorityPatch(desired: const [], published: null).isEmpty, isTrue);
    },
  );
}
