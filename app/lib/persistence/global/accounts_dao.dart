// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/security/vault.dart';

class AccountsDao extends DatabaseAccessor<GlobalDatabase> {
  AccountsDao(super.db);

  final _log = Logger('AccountsDao');
  Object? lastLoadError;

  StoredAccount _decode(AccountRecord row) {
    final account = StoredAccount.fromJson({
      ...jsonDecode(row.config) as Map<String, dynamic>,
      'id': row.accountId,
      'protocol': row.protocol,
      'displayName': row.displayName,
      'enabled': row.enabled,
    });
    if (account.userId != row.userId) {
      throw StateError('Account identity mismatch');
    }
    return account;
  }

  AccountRecordsCompanion _encode(StoredAccount account) =>
      AccountRecordsCompanion.insert(
        accountId: account.id,
        protocol: account.protocol.name,
        userId: account.userId,
        config: jsonEncode(account.config.toJson()),
        enabled: account.enabled,
        displayName: account.displayName.trim(),
      );

  Future<List<StoredAccount>> loadAll() async {
    lastLoadError = null;
    final accounts = <StoredAccount>[];
    try {
      final rows = await (select(
        attachedDatabase.accountRecords,
      )..orderBy([(r) => OrderingTerm.asc(r.position)])).get();
      for (final row in rows) {
        try {
          accounts.add(_decode(row));
        } catch (error) {
          lastLoadError ??= error;
          _log.warning('Invalid account record', error.runtimeType);
        }
      }
    } catch (error) {
      lastLoadError = error;
      _log.severe('Account read failed', error.runtimeType);
    }
    return accounts;
  }

  Future<void> saveAll(List<StoredAccount> accounts) => transaction(() async {
    await delete(attachedDatabase.accountRecords).go();
    for (final account in _enforceUniqueAccounts(accounts)) {
      await into(attachedDatabase.accountRecords).insert(_encode(account));
    }
  });

  Future<void> upsert(StoredAccount account) async {
    final session = Vault.instance.session;
    await transaction(() async {
      final table = attachedDatabase.accountRecords;
      final matches =
          await (select(table)..where(
                (r) =>
                    r.accountId.equals(account.id) |
                    (r.protocol.equals(account.protocol.name) &
                        r.userId.equals(account.userId)),
              ))
              .get();
      Vault.instance.checkSession(session);
      if (matches.isEmpty) {
        await into(table).insert(_encode(account));
        return;
      }
      for (final row in matches) {
        _decode(row);
      }
      final owner = matches.firstWhere(
        (r) => r.accountId == account.id,
        orElse: () => matches.single,
      );
      if (matches.length > 1) {
        await (delete(table)..where(
              (r) => r.position.equals(
                matches.firstWhere((r) => r != owner).position,
              ),
            ))
            .go();
      }
      await (update(table)..where((r) => r.position.equals(owner.position)))
          .write(_encode(account.copyWith(id: owner.accountId)));
    });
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

  Future<void> remove(String id) async {
    await (delete(
      attachedDatabase.accountRecords,
    )..where((r) => r.accountId.equals(id))).go();
  }

  /// True when no accounts are stored (show first-run login).
  Future<bool> get isEmpty async => (await loadAll()).isEmpty;
}
