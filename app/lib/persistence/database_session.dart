// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';

import 'package:resonchat/security/vault.dart';

final _openStores = <String>{};

/// Reserve the name before any async work and keep it until shutdown ends.
Future<QueryExecutor> openDatabaseSession(
  String name,
  Future<QueryExecutor> Function() open,
) async {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(name)) {
    throw ArgumentError('Invalid database identifier');
  }
  final session = Vault.instance.session;
  if (!_openStores.add(name)) throw StateError('Database already open');
  QueryExecutor? executor;
  try {
    executor = await open();
    Vault.instance.checkSession(session);
    return executor
        .interceptWith(_SessionGuard(session))
        .interceptWith(_Lifetime(name), sticky: false);
  } catch (_) {
    try {
      await executor?.close();
    } finally {
      _openStores.remove(name);
    }
    rethrow;
  }
}

class _Lifetime extends QueryInterceptor {
  _Lifetime(this.name);
  final String name;
  Future<void>? _closing;
  @override
  Future<void> close(QueryExecutor inner) => _closing ??= _close(inner);
  Future<void> _close(QueryExecutor inner) async {
    try {
      await inner.close();
    } finally {
      _openStores.remove(name);
    }
  }
}

/// Drift calls ensureOpen before use, even for already-open databases.
/// Leave rollback and close available while the runtime drains.
class _SessionGuard extends QueryInterceptor {
  _SessionGuard(this.session);
  final int session;
  @override
  Future<bool> ensureOpen(
    QueryExecutor executor,
    QueryExecutorUser user,
  ) async {
    Vault.instance.checkSession(session);
    final result = await executor.ensureOpen(user);
    Vault.instance.checkSession(session);
    return result;
  }
}
