// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/chat/mam_prefs.dart';

void main() {
  const jid = 'juliet@example.org';
  const feature = 'urn:xmpp:mam:prefs:0';
  final never = RetentionPolicy(policy: MamRetention.never);
  final roster = RetentionPolicy(policy: MamRetention.roster);
  final week = RetentionPolicy.days(7);
  const tokens = {
    'never': MamRetention.never,
    'only-muc': MamRetention.onlyMuc,
    'roster': MamRetention.roster,
    'always': MamRetention.always,
    'unlimited': MamRetention.unlimited,
  };
  final states = [
    for (final cap in [null, 1, 7, 30, 365, 3650]) ...[
      for (final policy in [null, ...MamRetention.values])
        RetentionPolicy(policy: policy, maxDays: cap),
      RetentionPolicy(unrecognised: 'future', maxDays: cap),
    ],
  ];

  test('the wire vocabulary distinguishes extensions from known policies', () {
    for (final e in tokens.entries) {
      expect(parseRetention(e.key).policy, e.value);
      expect(e.value.token, e.key);
    }
    for (final token in ['', 'NEVER', 'always ', '30', 'only_muc']) {
      final value = parseRetention(token);
      expect(value.policy, isNull);
      expect(value.unrecognised, token);
    }
  });

  test('invalid local settings fail before serialization', () {
    expect(() => RetentionPolicy.days(0), throwsArgumentError);
    expect(() => RetentionPolicy(maxDays: -1), throwsArgumentError);
    expect(
      () => RetentionPolicy(policy: MamRetention.never, unrecognised: 'x'),
      throwsArgumentError,
    );
  });

  test('server caps are positive integers independent of the policy', () {
    for (final raw in [null, '', '0', '-1', 'soon', '1.5', ' 30', '30 ']) {
      expect(parseRetention('roster', max: raw), roster, reason: 'max=$raw');
    }
    expect(parseRetention(null, max: '007'), week);
    expect(parseRetention(null, max: '1000000').maxDays, 1000000);
  });

  test('ignore unrelated elements and overrides without an address', () {
    expect(parseMamPrefs(const MamPrefsElement('message')), isNull);
    expect(
      parseMamPrefs(const MamPrefsElement('prefs', namespace: 'other')),
      isNull,
    );
    final prefs = parseMamPrefs(
      const MamPrefsElement(
        'prefs',
        children: [
          MamPrefsElement('with'),
          MamPrefsElement('with', attributes: {'jid': '  '}),
          MamPrefsElement('subject', attributes: {'jid': jid}),
          MamPrefsElement('with', namespace: 'other', attributes: {'jid': jid}),
        ],
      ),
    )!;
    expect(prefs.overrides, isEmpty);
    expect(prefs.defaultRetention, isNull);
  });

  test('writes sorted bare overrides and retains unknown tokens', () {
    final prefs = MamPrefs(
      resource: 'phone',
      defaultRetention: week,
      overrides: {
        '$jid/phone': never,
        'a@example.org': parseRetention('future', max: '30'),
      },
    );
    final wire = toPrefsElement(prefs);
    expect(wire.namespace, feature);
    expect(wire.children.map((c) => c.namespace), everyElement(feature));
    expect(
      wire.toXml(),
      "<prefs max='7' to='phone'><with jid='a@example.org' default='future' max='30'/>"
      "<with jid='$jid' default='never'/></prefs>",
    );
  });

  test(
    'default and override round trip independently, including cap-only forms',
    () {
      for (final p in states) {
        final prefs = MamPrefs(defaultRetention: p, overrides: {jid: p});
        final wire = toPrefsElement(prefs);
        final restored = parseMamPrefs(wire)!;
        expect(
          restored.defaultRetention,
          p == RetentionPolicy() ? isNull : p,
          reason: '$p',
        );
        expect(restored.overrides, {jid: p});
        expect(toPrefsElement(restored).toXml(), wire.toXml());
      }
      expect(states.toSet(), hasLength(states.length));
    },
  );

  test(
    'removing an override restores inheritance without mutating earlier forms',
    () {
      final base = MamPrefs(defaultRetention: roster, resource: 'phone');
      final changed = base.withOverride('$jid/phone', never).withDefault(week);
      expect(effectiveRetention(prefs: base, conversation: jid), roster);
      expect(
        effectiveRetention(prefs: changed, conversation: '$jid/tablet'),
        never,
      );
      expect(
        changed.withOverride('$jid/tablet', null).overrideFor(jid),
        isNull,
      );
      expect(changed.resource, 'phone');
      expect(
        effectiveRetention(prefs: changed, conversation: 'other@example.org'),
        week,
      );
    },
  );

  test('a reply scoped to a device cannot stand for the whole account', () {
    const form = MamPrefsElement('prefs', attributes: {'to': 'phone'});
    final scoped = parseMamPrefs(form);
    expect(appliesToResource(scoped, 'phone'), isTrue);
    expect(appliesToResource(scoped, null), isFalse);
    expect(appliesToResource(scoped, 'tablet'), isFalse);
    expect(
      appliesToResource(parseMamPrefs(form, resource: 'tablet'), 'tablet'),
      isTrue,
    );
    expect(appliesToResource(MamPrefs(), 'phone'), isTrue);
    expect(appliesToResource(null, null), isFalse);
  });

  test(
    'writes require readable discovery, advertised support and a loaded form',
    () {
      for (final (readable, features, expected) in [
        (false, [feature], MamPrefsSupport.unknown),
        (true, ['other'], MamPrefsSupport.unsupported),
        (true, [feature], MamPrefsSupport.supported),
      ]) {
        final support = supportFromFeatures(
          features,
          featuresReadable: readable,
        );
        expect(support, expected);
        final supported = expected == MamPrefsSupport.supported;
        expect(serverSupportsMamPrefs(support), supported);
        expect(support.honoured, supported);
        expect(mayWritePreferences(support: support, current: null), isFalse);
        expect(
          mayWritePreferences(support: support, current: MamPrefs()),
          supported,
        );
      }
    },
  );

  test('only an explicitly uncapped unlimited policy reads as indefinite', () {
    for (final policy in <RetentionPolicy?>[null, ...states]) {
      final prefs = MamPrefs(defaultRetention: policy);
      final summary = privacySummary(prefs);
      expect(
        summary.contains('with no limit on how long'),
        policy?.policy == MamRetention.unlimited && policy?.maxDays == null,
        reason: '$policy',
      );
      expect(
        conversationPrivacySummary(prefs, jid),
        startsWith('In this conversation, as everywhere else,'),
      );
      if (policy == null) {
        expect(summary, contains('has not said'));
        continue;
      }
      expect(policy.keepsNothing, policy == never);
      final override = conversationPrivacySummary(
        prefs.withOverride(jid, policy),
        jid,
      );
      expect(override, startsWith('In this conversation, '));
      expect(override, isNot(contains('as everywhere else')));
      if (policy.unrecognised != null) {
        expect(summary, contains('"future"'));
      } else if (policy.policy == MamRetention.never) {
        expect(summary, endsWith('none of your messages.'));
      } else if (policy.maxDays != null) {
        final days = policy.maxDays;
        if (days == 1) expect(summary, isNot(contains('1 days')));
        expect(
          summary,
          contains(days == 1 ? '1 day' : '$days days'),
          reason: '$policy',
        );
      }
    }
  });

  test('message scope and deletion time are separate claims', () {
    expect(
      privacySummary(MamPrefs(defaultRetention: roster)),
      allOf(contains('contact list'), contains('has not said when')),
    );
    expect(
      privacySummary(MamPrefs(defaultRetention: week)),
      contains('has not said which'),
    );
    expect(
      privacySummary(MamPrefs(defaultRetention: parseRetention('only-muc'))),
      contains('group chat'),
    );
    expect(mamPrefsCaveat, contains('does not delete'));
  });

  test('scope outranks the cap and never cannot be shortened further', () {
    for (final a in states) {
      for (final b in states) {
        final scopeA = a.policy;
        final scopeB = b.policy;
        final shorterCap =
            b.maxDays != null && (a.maxDays == null || b.maxDays! < a.maxDays!);
        final bool shorter;
        if (scopeA != null && scopeB != null) {
          final order = tokens.values.toList();
          shorter = scopeA == scopeB
              ? scopeA != MamRetention.never && shorterCap
              : order.indexOf(scopeB) < order.indexOf(scopeA);
        } else {
          shorter =
              a.unrecognised == null &&
              scopeA == null &&
              a.maxDays != null &&
              (scopeB == MamRetention.never ||
                  (scopeB == null && b.unrecognised == null && shorterCap));
        }
        expect(shortensRetention(a, b), shorter, reason: '$a -> $b');
      }
    }
    expect(shortensRetention(null, never), isFalse);
    expect(shortensRetention(week, null), isFalse);
  });

  test('confirmation distinguishes shortening, missing information and unsupported writes', () {
    for (final (before, after, support, expected) in [
      (
        week,
        never,
        MamPrefsSupport.supported,
        [(MamChangeKind.shorterRetention, true)],
      ),
      (never, week, MamPrefsSupport.supported, <(MamChangeKind, bool)>[]),
      (
        roster,
        never,
        MamPrefsSupport.unsupported,
        [
          (MamChangeKind.shorterRetention, true),
          (MamChangeKind.mayNotTakeEffect, true),
        ],
      ),
      (
        null,
        week,
        MamPrefsSupport.unknown,
        [
          (MamChangeKind.unknownCurrent, false),
          (MamChangeKind.mayNotTakeEffect, false),
        ],
      ),
      for (final unknown in [
        RetentionPolicy(),
        parseRetention('future', max: '7'),
      ])
        (
          unknown,
          never,
          MamPrefsSupport.supported,
          [(MamChangeKind.unknownCurrent, false)],
        ),
    ]) {
      final warnings = warningsBeforeChange(
        current: before,
        next: after,
        support: support,
      );
      expect(
        warnings.map((w) => (w.kind, w.needsConfirmation)),
        expected,
        reason: '$before -> $after on $support',
      );
      for (final warning in warnings) {
        expect(warning.title, isNotEmpty);
        expect(warning.consequence, isNotEmpty);
      }
    }
  });
}
