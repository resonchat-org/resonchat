// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:test/test.dart';

import 'package:resonchat/protocols/xmpp/chat/delete_timer.dart';

void main() {
  final armed = DateTime.utc(2026);
  const hour = Duration(hours: 1);
  const tick = Duration(microseconds: 1);
  final now = armed.add(hour);

  test('only known persisted intervals enable local deletion', () {
    for (final (token, age) in [
      ('30s', const Duration(seconds: 30)),
      ('1h', hour),
      ('1d', const Duration(days: 1)),
      ('1w', const Duration(days: 7)),
    ]) {
      final interval = DeleteInterval.fromStored(token);
      expect(interval.stored, token);
      expect(interval.age, age);
      expect(interval.deletes, isTrue);
      expect(interval.label, isNotEmpty);
      expect(interval.description, contains('this device'));
    }
    for (final bad in [null, '', 'off', '1H', '0', '-1h', ' 1h', '1y']) {
      expect(DeleteInterval.fromStored(bad), DeleteInterval.off, reason: bad);
    }
    expect(DeleteInterval.off.age, isNull);
    expect(DeleteInterval.off.description, contains('Keep'));
    expect(DeleteIntervalText.locality, contains('server'));
  });

  test(
    'arming and expiry are inclusive, clock rollback cannot expire a row',
    () {
      for (final (start, time, clock, due) in [
        (null, armed, now, false),
        (armed, armed.subtract(tick), now, false),
        (armed, armed, now.subtract(tick), false),
        (armed, armed, now, true),
        (armed, armed.add(tick), now.add(tick), true),
        (armed, now, armed, false),
      ]) {
        expect(
          isEligibleForDeletion(
            interval: hour,
            armedAt: start,
            timestamp: time,
            now: clock,
            pinned: false,
            outgoing: false,
            hasDraft: false,
          ),
          due,
          reason: 'armed=$start, message=$time, now=$clock',
        );
      }
    },
  );

  StoredMessage row(
    int id, {
    bool pinned = false,
    bool outgoing = false,
    DateTime? at,
  }) => (id: id, timestamp: at ?? armed, pinned: pinned, outgoing: outgoing);

  DeleteBatch sweep(
    List<StoredMessage> rows, {
    Duration? interval = hour,
    int limit = kMaxDeleteBatch,
    bool draft = false,
  }) => deleteBatchFor(
    interval: interval,
    armedAt: armed,
    now: now.add(hour),
    hasDraft: draft,
    rows: rows,
    limit: limit,
  );

  test('disabled, invalid or draft-held sweeps return no work', () {
    final rows = [row(1)];
    for (final batch in [
      for (final interval in [null, Duration.zero, -hour])
        sweep(rows, interval: interval),
      sweep(rows, draft: true),
      sweep(rows, limit: 0),
      sweep([]),
    ]) {
      expect(batch.ids, isEmpty);
      expect(batch.moreRemaining, isFalse);
    }
    expect(
      isEligibleForDeletion(
        interval: hour,
        armedAt: armed,
        timestamp: armed,
        now: now,
        pinned: false,
        outgoing: false,
        hasDraft: true,
      ),
      isFalse,
    );
  });

  test('exempt and duplicate rows consume no slots, ties break by id', () {
    final rows = [
      row(1, pinned: true),
      row(2, outgoing: true),
      row(3, at: now),
      row(5),
      row(4),
      row(4),
      row(6, at: now.add(tick)),
    ];
    final batch = sweep(rows, limit: 2);
    expect(batch.ids, [4, 5]);
    expect(batch.moreRemaining, isTrue);
    expect(() => batch.ids.clear(), throwsUnsupportedError);
    final full = sweep(rows, limit: 3);
    expect(full.ids, [4, 5, 3]);
    expect(full.moreRemaining, isFalse);
  });

  test('default sweep bounds a large backlog', () {
    final batch = sweep(List.generate(501, (i) => row(500 - i)));
    expect(batch.count, 500);
    expect(batch.moreRemaining, isTrue);
    expect(batch.ids.last, 499);
  });

  test('recovery needs a valid id, an address and another copy', () {
    for (final (pinned, addressable, copy, reason) in [
      (true, true, true, UndeleteRefusal.stillHere),
      (false, false, true, UndeleteRefusal.unaddressable),
      (false, true, false, UndeleteRefusal.nothingLeftToFetchFrom),
      (false, true, true, null),
    ]) {
      expect(
        undeleteRefusal(
          pinned: pinned,
          addressable: addressable,
          copyExistsElsewhere: copy,
        ),
        reason,
      );
      expect(
        canUndelete(
          messageId: 1,
          pinned: pinned,
          addressable: addressable,
          copyExistsElsewhere: copy,
        ),
        reason == null,
      );
    }
    expect(
      canUndelete(messageId: 0, addressable: true, copyExistsElsewhere: true),
      isFalse,
    );
  });
}
