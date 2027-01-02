// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';

class _Timeline extends Fake implements mx.Timeline {
  int cancellations = 0;
  @override
  void cancelSubscriptions() => cancellations++;
  @override
  bool get canRequestHistory => true;
}

class _Room extends Fake implements mx.Room {
  final opened = <_Timeline>[];
  @override
  Future<mx.Timeline> getTimeline({
    void Function(int)? onChange,
    void Function(int)? onRemove,
    void Function(int)? onInsert,
    void Function()? onNewEvent,
    void Function()? onUpdate,
    mx.EventId? eventContextId,
    int? limit,
  }) async {
    final timeline = _Timeline();
    opened.add(timeline);
    return timeline;
  }
}

class _Paths extends Fake implements DownloadsDao {
  final started = Completer<void>();
  final result = Completer<Map<String, String>>();
  @override
  Future<Map<String, String>> paths(String chat) {
    started.complete();
    return result.future;
  }
}

class _Store extends Fake implements DriftMatrixStore {
  @override
  final _Database db = _Database();
}

class _Database extends Fake implements AccountDatabase {
  @override
  _Paths downloadsDao = _Paths();
}

class _Session extends Fake implements MatrixSession {
  @override
  late final rooms = MatrixRooms(this);
  @override
  final _Store store = _Store();
  final source = _Room();
  @override
  mx.Room room(String id) => source;
}

void main() {
  late _Session session;
  late MatrixTimeline timeline;
  setUp(() {
    session = _Session();
    timeline = MatrixTimeline(session, '!room:test');
    addTearDown(timeline.close);
  });

  test(
    'failed media load releases the SDK timeline and allows retry',
    () async {
      final first = timeline.olderHistoryExhausted();
      final second = timeline.olderHistoryExhausted();
      final thread = timeline.loadThread(r'$root');
      final paths = session.store.db.downloadsDao;
      await paths.started.future;
      final checks = [
        for (final call in [first, second]) expectLater(call, throwsStateError),
      ];
      paths.result.completeError(StateError('unavailable'));
      await Future.wait(checks);
      await thread;
      expect(session.source.opened.single.cancellations, 1);

      session.store.db.downloadsDao = _Paths()..result.complete({});
      expect(await timeline.olderHistoryExhausted(), isFalse);
      expect(await timeline.olderHistoryExhausted(), isFalse);
      expect(session.source.opened, hasLength(2));
      timeline.close();
      expect(session.source.opened.last.cancellations, 1);
    },
  );

  test(
    'close during loading never publishes or reopens a cancelled timeline',
    () async {
      final pending = timeline.olderHistoryExhausted();
      final paths = session.store.db.downloadsDao;
      await paths.started.future;
      timeline.close();
      paths.result.complete({});
      await expectLater(pending, throwsStateError);
      await expectLater(timeline.olderHistoryExhausted(), throwsStateError);
      expect(session.source.opened.single.cancellations, 1);
    },
  );
}
