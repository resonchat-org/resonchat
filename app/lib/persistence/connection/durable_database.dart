// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:drift/backends.dart';

/// Run persistence inside Drift's sequential executor. An interceptor around
/// the executor would release its lock before IndexedDB commits, allowing a
/// second write to be acknowledged by the first write's flush.
class DurableDatabase extends DatabaseDelegate {
  DurableDatabase(
    this._inner, {
    required this.autocommit,
    required this.flush,
    required this.release,
  });
  final DatabaseDelegate _inner;
  final bool Function() autocommit;
  final Future<void> Function()? flush;
  final Future<void> Function() release;
  bool _failed = false;

  @override
  FutureOr<bool> get isOpen => _inner.isOpen;
  @override
  Future<void> open(QueryExecutorUser user) => _inner.open(user);
  @override
  TransactionDelegate get transactionDelegate => _inner.transactionDelegate;

  // installSchema writes the version inside the schema transaction.
  @override
  DbVersionDelegate get versionDelegate => OnOpenVersionDelegate(
    () => (_inner.versionDelegate as DynamicVersionDelegate).schemaVersion,
  );

  Future<T> _execute<T>(Future<T> Function() action) async {
    if (_failed) throw StateError('Reopen database after failed commit');
    try {
      return await action();
    } finally {
      // Also cover ROLLBACK and statements with RETURNING.
      if (flush != null && autocommit()) {
        try {
          await flush!();
        } catch (_) {
          // The mirror has already advanced. Never write later dirty pages
          // on top of an older persistent snapshot.
          _failed = true;
          rethrow;
        }
      }
    }
  }

  @override
  Future<void> runCustom(String statement, List<Object?> args) =>
      _execute(() => _inner.runCustom(statement, args));
  @override
  Future<int> runInsert(String statement, List<Object?> args) =>
      _execute(() => _inner.runInsert(statement, args));
  @override
  Future<int> runUpdate(String statement, List<Object?> args) =>
      _execute(() => _inner.runUpdate(statement, args));
  @override
  Future<QueryResult> runSelect(String statement, List<Object?> args) =>
      _execute(() => _inner.runSelect(statement, args));
  @override
  Future<void> runBatched(BatchedStatements statements) =>
      _execute(() => _inner.runBatched(statements));
  @override
  Future<void> close() async {
    await _inner.close();
    // IndexedDbFileSystem.close() implicitly persists pending writes.
    if (!_failed) await release();
  }
}
