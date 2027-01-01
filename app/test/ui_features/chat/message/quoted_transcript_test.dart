// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/ui_features/chat/message/quoted_transcript.dart';

QuotedTranscriptItem _item({
  required String id,
  required String body,
  required String sender,
  required DateTime time,
}) {
  return QuotedTranscriptItem(
    id: id,
    body: body,
    timestamp: time,
    senderKey: sender,
    senderLabel: sender,
  );
}

void main() {
  final t0 = DateTime(2024, 1, 1, 12, 0);

  test('quoteMessageBody prefixes every line', () {
    expect(quoteMessageBody('a\nb'), '> a\n> b\n');
  });

  test('single message has header and quoted body', () {
    final text = formatQuotedTranscript([
      _item(id: '1', body: 'hello', sender: 'alice', time: t0),
    ]);
    expect(
      text,
      '2024-01-01 12:00 - alice:\n'
      '> hello',
    );
  });

  test('same sender within Conversations 90s window merges header', () {
    final text = formatQuotedTranscript([
      _item(id: '1', body: 'one', sender: 'alice', time: t0),
      _item(
        id: '2',
        body: 'two',
        sender: 'alice',
        time: t0.add(const Duration(seconds: 90)),
      ),
    ]);
    expect(
      text,
      '2024-01-01 12:00 - alice:\n'
      '> one\n'
      '> two',
    );
    expect(parseMergedTranscript(text)!.single.body, 'one\ntwo');
  });

  test(
    'merged transcript preserves sender runs, blank lines and inner quotes',
    () {
      final text = formatQuotedTranscript([
        _item(id: '1', body: 'hello\n\n> original', sender: 'alice', time: t0),
        _item(id: '2', body: 'again', sender: 'alice', time: t0),
        _item(id: '3', body: 'yes', sender: 'B - C:', time: t0),
      ]);
      for (final input in [text, text.replaceAll('\n', '\r\n')]) {
        final groups = parseMergedTranscript(input)!;
        expect(groups.map((g) => g.sender), ['alice', 'B - C:']);
        expect(groups.first.timestamp, '2024-01-01 12:00');
        expect(groups.first.body, 'hello\n\n> original\nagain');
        expect(groups.first.nested, isNull);
        expect(groups.last.body, 'yes');
      }
    },
  );

  test(
    'nested forwards keep boundaries between messages by the same sender',
    () {
      String merge(List<String> bodies) => formatQuotedTranscript([
        for (final (i, body) in bodies.indexed)
          _item(id: '$i', body: body, sender: 'alice', time: t0),
      ]);
      final inner = merge(['first', 'second']);
      final middle = merge(['before', inner, inner, 'after']);
      final outer = parseMergedTranscript(merge([middle, 'last']))!;
      expect(outer.last.body, 'last');
      final entries = outer.first.nested!;
      expect(entries.map((g) => g.body), ['before', inner, inner, 'after']);
      expect(entries[1].nested!.single.body, 'first\nsecond');
      expect(entries[2].nested!.single.body, 'first\nsecond');
    },
  );

  test('partial transcripts and standalone quotes stay ordinary text', () {
    const header = '2024-01-01 12:00 - alice:';
    for (final body in [
      '> one\n> two',
      '2024-02-30 12:00 - alice:\n> one\n> two',
      '$header\n> one',
      '$header\n> one\n> two\ncomment',
      '$header\n> one\n> two\n\n$header\n> ',
      '$header\n> one\n\nno timestamp:\n> two',
    ]) {
      expect(parseMergedTranscript(body), isNull, reason: body);
    }
  });

  test('gap over Conversations 90s window repeats header', () {
    final text = formatQuotedTranscript([
      _item(id: '1', body: 'one', sender: 'alice', time: t0),
      _item(
        id: '2',
        body: 'two',
        sender: 'alice',
        time: t0.add(const Duration(seconds: 91)),
      ),
    ]);
    expect(
      text,
      '2024-01-01 12:00 - alice:\n'
      '> one\n'
      '\n'
      '2024-01-01 12:01 - alice:\n'
      '> two',
    );
  });

  test('other sender interrupts merge', () {
    final text = formatQuotedTranscript([
      _item(id: '1', body: 'a1', sender: 'alice', time: t0),
      _item(
        id: '2',
        body: 'b',
        sender: 'bob',
        time: t0.add(const Duration(seconds: 10)),
      ),
      _item(
        id: '3',
        body: 'a2',
        sender: 'alice',
        time: t0.add(const Duration(seconds: 20)),
      ),
    ]);
    expect(
      text,
      '2024-01-01 12:00 - alice:\n'
      '> a1\n'
      '\n'
      '2024-01-01 12:00 - bob:\n'
      '> b\n'
      '\n'
      '2024-01-01 12:00 - alice:\n'
      '> a2',
    );
  });

  test('sorts chronologically regardless of input order', () {
    final text = formatQuotedTranscript([
      _item(
        id: '2',
        body: 'later',
        sender: 'alice',
        time: t0.add(const Duration(seconds: 20)),
      ),
      _item(id: '1', body: 'first', sender: 'alice', time: t0),
    ]);
    expect(text, contains('> first\n> later'));
  });
}
