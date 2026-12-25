// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/domain/conversation/local_nickname.dart';

void main() {
  const jid = 'alex@example.org';

  test('storage preserves trimmed names and counts Unicode scalar values', () {
    for (final name in ['Alex Chen', '👨‍👩‍👧‍👦', '😀' * 64]) {
      final nick = LocalNickname.tryParse('  $name\u00a0')!;
      expect(nick.value, name);
      expect(nick.encode(), '1$name');
      expect({nick, LocalNickname.decode(nick.encode())}, hasLength(1));
    }
  });

  test('input and stored names use the same validation before trimming', () {
    expect(LocalNickname.tryParse(null), isNull);
    for (final value in [
      '',
      ' \u3000',
      '\u200D\uFE0F',
      'a' * 65,
      '😀' * 65,
      for (final hidden in [
        '\t',
        '\n',
        '\x00',
        '\x7f',
        '\x85',
        '\x9f',
        '\u00ad',
        '\u200B',
        '\u200e',
        '\u202e',
        '\u2060',
        '\u2066',
        '\ufeff',
        '\ud800',
        '\udfff',
        '\ue000',
        '\ufff9',
        '\u{F0000}',
        '\u{10FFFD}',
      ]) ...['Alex$hidden', '$hidden Bob'],
    ]) {
      expect(
        LocalNickname.tryParse(value),
        isNull,
        reason: value.codeUnits.toString(),
      );
      expect(
        LocalNickname.decode('1$value'),
        isNull,
        reason: value.codeUnits.toString(),
      );
    }
  });

  test('invalid storage versions cannot turn into display text', () {
    for (final raw in [null, '', '1', 'Alex', '2Alex']) {
      expect(LocalNickname.decode(raw), isNull);
    }
  });

  test(
    'a local alias takes precedence over roster, room and address fallbacks',
    () {
      for (final (stored, title, room, person, group) in [
        ('1Al', 'Alex', 'Team', 'Al', 'Al'),
        ('2Al', ' Alex ', ' Team ', 'Alex', 'Team'),
        (null, ' Title ', '', 'Title', 'Title'),
        (null, ' ', ' ', jid, jid),
      ]) {
        for (final isRoom in [false, true]) {
          expect(
            conversationDisplayName(
              storedLocalNickname: stored,
              title: title,
              roomTitle: room,
              jid: jid,
              isRoom: isRoom,
            ),
            isRoom ? group : person,
          );
        }
      }
      expect(
        displayName(
          localNickname: null,
          rosterTitle: 'Occupant',
          jid: jid,
          isRoom: true,
        ),
        jid,
      );
      for (final isRoom in [false, true]) {
        expect(
          displayName(
            localNickname: null,
            rosterTitle: '',
            jid: '',
            isRoom: isRoom,
          ),
          unknownName,
        );
      }
      expect(displayNameHeading('Al', 'Alex'), 'Al (Alex)');
      expect(displayNameHeading('Al', 'Al'), 'Al');
      expect(displayNameHeading('Al', ' '), 'Al');
    },
  );

  test(
    'mentions use the full room nick and report distinct case collisions',
    () {
      final m = mentionFor(
        nick: ' Alex B ',
        localNickname: 'Local',
        occupants: [
          '',
          'Alex B',
          'alex b',
          ' alex b ',
          'ALEX B',
          'Alex Brown',
          'Local',
        ],
      )!;
      expect(m.text, '@Alex B');
      expect(m.ambiguous, isTrue);
      expect(m.collidesWith, ['alex b', 'ALEX B']);
      expect(
        mentionFor(nick: 'Alex', occupants: ['Alex', 'Alexander'])!.ambiguous,
        isFalse,
      );
      for (final nick in [' ', 'A\u200BB']) {
        expect(mentionFor(nick: nick, occupants: []), isNull);
      }
    },
  );

  test(
    'initials prefer letters across scripts and preserve emoji sequences',
    () {
      for (final (name, initial) in [
        ('  ', 'A'),
        ('😀 party', 'P'),
        ('2王', '王'),
        ('😀𠀀', '𠀀'),
        ('٣ع', 'ع'),
        ('!अ', 'अ'),
        ('\u200B\x1b bob', 'B'),
        ('\u200D😀🎉', '😀'),
        ('A\u200DB', 'A\u200DB'),
        for (final glyph in ['👨‍👩‍👧‍👦', '👍🏽', '🇯🇵', '✈️', '1'])
          (glyph, glyph),
      ]) {
        expect(firstInitial(name, jid), initial, reason: name);
      }
      for (final hidden in [
        '',
        '\u200B',
        '\u200D\uFE0F',
        '\u{E0020}\u{E007F}',
        '\u{10FFFD}',
      ]) {
        expect(firstInitial(hidden, ''), unknownName);
      }
    },
  );
}
