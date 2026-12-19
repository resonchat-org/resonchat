// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/chat/edit_history.dart';

void main() {
  final now = DateTime.utc(2026);
  const empty = EditHistory.empty();
  EditHistory restore(EditHistory h) => decodeEditHistory(encodeEditHistory(h));

  test('a correction is a replay only when both body and track match', () {
    for (final (body, track, replay) in [
      ('a', 'OM', true),
      ('b', 'OM', false),
      ('a', 'O2', false),
    ]) {
      expect(
        isNoOpCorrection(
          currentBody: 'a',
          currentTrack: 'OM',
          newBody: body,
          newTrack: track,
        ),
        replay,
      );
    }
  });

  test('record edits in arrival order even when timestamps go backwards', () {
    final first = recordEdit(empty, 'original', 'OM', now);
    final earlier = now.subtract(const Duration(hours: 1));
    final history = restore(recordEdit(first, 'second', 'O2', earlier));
    expect(history.versions, [
      MessageVersion(body: 'original', track: 'OM', replacedAt: now),
      MessageVersion(body: 'second', track: 'O2', replacedAt: earlier),
    ]);
    expect(first.versions, hasLength(1));
    expect(originalBody(history), 'original');
    expect(redactEditHistory(history), contains('original'));
    expect(isEdited(history), isTrue);
  });

  test(
    'only the last five versions survive and truncation survives storage',
    () {
      var history = empty;
      for (var i = 0; i < 5; i++) {
        history = recordEdit(history, 'v$i', 'OM', now);
      }
      expect(originalBody(restore(history)), 'v0');
      for (var i = 5; i < 8; i++) {
        history = restore(recordEdit(history, 'v$i', 'OM', now));
        expect(history.versions, hasLength(5));
        expect(history.oldestVersion!.body, 'v${i - 4}');
        expect(history.versions.last.body, 'v$i');
        expect(originalBody(history), isNull);
        expect(redactEditHistory(history), kHistoryTruncatedNotice);
      }
    },
  );

  test('decoding also bounds oversized histories', () {
    final h = decodeEditHistory(
      jsonEncode({
        'droppedOldest': false,
        'versions': [
          for (var i = 0; i < 9; i++)
            {'body': 'v$i', 'track': 'OM', 'at': now.toIso8601String()},
        ],
      }),
    );
    expect(h.oldestVersion!.body, 'v4');
    expect(h.droppedOldest, isTrue);
  });

  test('no edits and an edit to an empty original remain distinct', () {
    for (final raw in [null, '', encodeEditHistory(empty)]) {
      final h = decodeEditHistory(raw);
      expect(isEdited(h), isFalse);
      expect(originalBody(h), isNull);
      expect(redactEditHistory(h), kHistoryEmptyNotice);
    }
    final h = restore(recordEdit(empty, '', 'OM', now));
    expect(originalBody(h), '');
    expect(redactEditHistory(h), kHistoryEmptyOriginalNotice);
  });

  test(
    'corrupt entries make the entire history unreadable and block edits',
    () {
      for (final bad in [
        '{',
        'null',
        '{}',
        for (final entry in [
          1,
          {'body': 1},
          {'body': 'a', 'track': 2},
          {'body': 'bad', 'track': 'OM', 'at': '?'},
        ])
          jsonEncode({
            'droppedOldest': false,
            'versions': [
              {'body': 'ok', 'track': 'OM', 'at': now.toIso8601String()},
              entry,
            ],
          }),
      ]) {
        final h = decodeEditHistory(bad);
        expect(h.state, EditHistoryState.unreadable, reason: bad);
        expect(h.versions, isEmpty);
        expect(isEdited(h), isTrue);
        expect(redactEditHistory(h), kHistoryUnreadableNotice);
        expect(restore(recordEdit(h, 'replacement', 'OM', now)), h);
      }
    },
  );

  test('retraction removes all text permanently, even after a late edit', () {
    for (final h in [
      empty,
      const EditHistory.unreadable(),
      recordEdit(empty, 'secret', 'OM', now),
    ]) {
      final cleared = onRetraction(h);
      expect(encodeEditHistory(cleared), '{"redacted":true}');
      expect(restore(recordEdit(cleared, 'later', 'OM', now)), cleared);
      expect(onRetraction(cleared), cleared);
      expect(cleared.oldestVersion, isNull);
      expect(isEdited(cleared), isFalse);
      expect(redactEditHistory(cleared), kHistoryRedactedNotice);
    }
  });

  test('unknown tracks are never labelled plaintext', () {
    for (final (token, label) in [
      ('NO', 'plaintext'),
      ('OM', 'standard OMEMO'),
      ('O2', 'post-quantum'),
      ('error', 'encrypted by something this app cannot read'),
      ('', kTrackUnknownLabel),
      ('future', kTrackUnknownLabel),
    ]) {
      expect(trackLabel(token), label, reason: token);
    }
  });
}
