// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';

import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/ui_features/chat/actions/message_selection.dart';

ChatMessage message(String id, {bool retracted = false, bool failed = false}) =>
    ChatMessage(
      id: id,
      eventId: id.isEmpty ? '' : 'e$id',
      conversationId: 'bob@example.org',
      sender: 'Alice',
      body: 'message $id',
      timestamp: DateTime(2026, 1, 1),
      security: failed
          ? const MessageSecurity.failed()
          : const MessageSecurity.plaintext(),
      incoming: true,
      sendStatus: 0,
      retracted: retracted,
    );

void main() {
  test('Select up to picks the range from the nearest selected message', () {
    final list = [message('1'), message('2'), message('3'), message('4')];
    expect(
      selectRangeUpTo(
        list,
        selected: {'e2'},
        targetId: 'e4',
      ).map((m) => m.eventId).toList(),
      ['e3', 'e4'],
    );
    expect(
      selectRangeUpTo(
        list,
        selected: {'e2'},
        targetId: 'e1',
      ).map((m) => m.eventId).toList(),
      ['e1'],
    );
    // The closest selected anchor wins when several are selected.
    expect(
      selectRangeUpTo(
        list,
        selected: {'e1', 'e3'},
        targetId: 'e4',
      ).map((m) => m.eventId).toList(),
      ['e4'],
    );
  });

  test(
    'Select up to skips unselectable rows and refuses over-limit ranges',
    () {
      final list = [
        message('1'),
        message('2', retracted: true),
        message('3', failed: true),
        message(''),
        message('4'),
      ];
      expect(
        selectRangeUpTo(
          list,
          selected: {'e1'},
          targetId: 'e4',
        ).map((m) => m.eventId).toList(),
        ['e4'],
      );
      expect(
        selectRangeUpTo(list, selected: {'e1'}, targetId: 'e4', limit: 1),
        isEmpty,
      );
      expect(selectRangeUpTo(list, selected: {'e1'}, targetId: 'e1'), isEmpty);
    },
  );

  test('bulk pin eligibility matches the single-message XMPP rules', () async {
    final list = [
      message('1'),
      message('2', retracted: true),
      message(''),
      message('collision'),
      message('4', failed: true),
    ];
    final ids = await pinnableSelectionIds(
      list,
      isUniqueTarget: (m) async => m.eventId != 'ecollision',
    );
    // Addressable, non-retracted and unambiguous rows are eligible; a
    // decryption failure does not by itself disqualify a local pin.
    expect(ids, ['e1', 'e4']);
  });

  test('bulk pin availability handles existing pins and mixed selections', () {
    expect(
      selectionPinAvailability(
        selectedIds: ['a', 'b', 'c'],
        pinnableIds: ['a', 'c'],
        pinnedIds: {'b'},
      ),
      (canPin: true, canUnpin: true),
    );
    expect(
      selectionPinAvailability(
        selectedIds: ['b'],
        pinnableIds: ['b'],
        pinnedIds: {'b'},
      ),
      (canPin: false, canUnpin: true),
    );
    expect(
      selectionPinAvailability(
        selectedIds: ['a'],
        pinnableIds: const [],
        pinnedIds: const {},
      ),
      (canPin: false, canUnpin: false),
    );
    // Matrix passes every selected id as pinnable, preserving old behaviour.
    expect(
      selectionPinAvailability(
        selectedIds: ['a'],
        pinnableIds: ['a'],
        pinnedIds: const {},
      ).canPin,
      isTrue,
    );
  });
}
