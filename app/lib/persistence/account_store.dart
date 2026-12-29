// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Multi-account credentials (Conversations `accounts` table), held in the
// platform keystore. Passwords never go into SQLite.

import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/security/vault.dart';

/// An account record with its local ID, login configuration and enabled state.
///
/// Use the public [Account] interface in views that do not need credentials.
class StoredAccount implements Account {
  const StoredAccount({
    required this.id,
    required this.config,
    this.enabled = true,
    this.displayName = '',
  });

  @override
  final String id;
  final AccountConfig config;
  @override
  final bool enabled;
  @override
  final String displayName;
  @override
  ProtocolId get protocol => config.protocol;
  @override
  String get userId => config.userId;
  AccountIdentity get identity => (protocol, userId);
  @override
  String get label =>
      displayName.trim().isEmpty ? config.defaultLabel : displayName.trim();

  StoredAccount copyWith({
    String? id,
    AccountConfig? config,
    bool? enabled,
    String? displayName,
  }) => StoredAccount(
    id: id ?? this.id,
    config: config ?? this.config,
    enabled: enabled ?? this.enabled,
    displayName: displayName ?? this.displayName,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'protocol': protocol.name,
    ...config.toJson(),
    'enabled': enabled,
    if (displayName.trim().isNotEmpty) 'displayName': displayName.trim(),
  };

  factory StoredAccount.fromJson(Map<String, dynamic> json) {
    final protocol = ProtocolId.values.byName(json['protocol'] as String);
    return StoredAccount(
      id: json['id'] as String,
      config: switch (protocol) {
        ProtocolId.matrix => MatrixConfig.fromJson(json),
        ProtocolId.xmpp => XmppConfig.fromJson(json),
      },
      enabled: json['enabled'] as bool,
      displayName: (json['displayName'] as String?)?.trim() ?? '',
    );
  }
}

/// Reads and writes the account list in the platform keystore.
class AccountStore {
  AccountStore({FlutterSecureStorage? storage})
    : _storage = ProtectedStorage(storage ?? platformKeyStore);

  // All instances share the same keystore entry.
  static final _lock = Lock();
  final ProtectedStorage _storage;
  final _log = Logger('AccountStore');
  static const _listKey = 'resonchat.accounts';

  /// Last [loadAll] failure. Callers must not [saveAll] an empty list over a
  /// failed read — that permanently wipes credentials (clear-cache cannot
  /// recover FlutterSecureStorage).
  Object? lastLoadError;

  /// Loads account records from secure storage, skipping malformed entries.
  ///
  /// Check [lastLoadError] before treating an empty result as a fresh install.
  Future<List<StoredAccount>> loadAll() => _lock.synchronized(_loadAll);

  Future<List<StoredAccount>> _loadAll() async {
    lastLoadError = null;
    try {
      final raw = await _storage.read(key: _listKey);
      if (raw != null) {
        final list = jsonDecode(raw) as List<dynamic>;
        // Skip corrupt entries rather than discarding the whole list.
        // Uniqueness by protocol identity is enforced on write ([saveAll] / [upsert]),
        // not by silently deleting rows on read.
        final out = <StoredAccount>[];
        for (final e in list) {
          try {
            out.add(
              StoredAccount.fromJson(Map<String, dynamic>.from(e as Map)),
            );
          } catch (err, st) {
            lastLoadError ??= err;
            _log.warning('skipping corrupt account entry', err.runtimeType, st);
          }
        }
        return out;
      }
      return <StoredAccount>[];
    } catch (e, st) {
      lastLoadError = e;
      _log.severe('account list read failed', e.runtimeType, st);
      // Must be growable for callers that mutate; empty + [lastLoadError] means
      // "unknown", not "user has no accounts".
      return <StoredAccount>[];
    }
  }

  /// Persists [accounts]. At most one row per protocol identity and per id — the store
  /// invariant. Callers that "add" must go through [upsert] / [addAndConnect]
  /// so a second login to the same identity updates credentials instead of forking
  /// a second SQLite identity.
  Future<void> saveAll(List<StoredAccount> accounts) =>
      _lock.synchronized(() => _saveAll(accounts));

  Future<void> _saveAll(List<StoredAccount> accounts) async {
    await _storage.write(
      key: _listKey,
      value: jsonEncode([
        for (final a in _enforceUniqueAccounts(accounts)) a.toJson(),
      ]),
    );
  }

  /// Insert or update one account. Same protocol identity always collapses onto the
  /// existing row's [StoredAccount.id] (never a second local identity).
  Future<void> upsert(StoredAccount account) =>
      _lock.synchronized(() => _upsert(account));

  Future<void> _upsert(StoredAccount account) async {
    final all = await _loadForUpdate();
    final byId = all.indexWhere((a) => a.id == account.id);
    final byIdentity = all.indexWhere((a) => a.identity == account.identity);

    if (byId >= 0) {
      // Replace before removing the other identity owner so byId stays valid.
      all[byId] = account;
      if (byIdentity >= 0 && byIdentity != byId) all.removeAt(byIdentity);
    } else if (byIdentity >= 0) {
      // Re-login / "add" of an address we already have: reuse that id.
      all[byIdentity] = account.copyWith(id: all[byIdentity].id);
    } else {
      all.add(account);
    }
    await _saveAll(all);
  }

  /// Write-side gate: at most one row per id and per protocol identity (first wins).
  List<StoredAccount> _enforceUniqueAccounts(List<StoredAccount> accounts) {
    final ids = <String>{};
    final identities = <AccountIdentity>{};
    final result = <StoredAccount>[];
    for (final account in accounts) {
      if (ids.contains(account.id) || identities.contains(account.identity)) {
        continue;
      }
      ids.add(account.id);
      identities.add(account.identity);
      result.add(account);
    }
    return result;
  }

  Future<List<StoredAccount>> _loadForUpdate() async {
    final accounts = await _loadAll();
    if (lastLoadError != null) {
      throw StateError('Refusing to overwrite an unreadable account list');
    }
    return accounts;
  }

  Future<void> remove(String id) => _lock.synchronized(() => _remove(id));

  Future<void> _remove(String id) async {
    final all = await _loadForUpdate();
    all.removeWhere((a) => a.id == id);
    await _saveAll(all);
  }

  /// True when no accounts are stored (show first-run login).
  Future<bool> get isEmpty async => (await loadAll()).isEmpty;
}

/// Random account id (Conversations-style UUID string).
String newAccountId() {
  final r = Random.secure();
  String hex(int n) => List.generate(
    n,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return '${hex(4)}-${hex(2)}-${hex(2)}-${hex(2)}-${hex(6)}';
}
