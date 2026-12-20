// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Process-wide shared preferences (SOCKS, locale, global track). Opened at
// app start. Account credentials stay in the keystore; chat data lives in
// per-account [AppDatabase] files.

import 'package:drift/drift.dart';

import 'package:resonchat/net/socks5_config.dart';
import 'package:resonchat/persistence/database_connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

part 'prefs_database.g.dart';

/// Key/value store for app-wide prefs (not account-scoped).
class Prefs extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [Prefs])
class PrefsDatabase extends _$PrefsDatabase {
  PrefsDatabase(super.e);

  @override
  int get schemaVersion => 1;

  Future<String?> getString(String key) async {
    final row = await (select(
      prefs,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setString(String key, String value) async {
    await into(prefs).insertOnConflictUpdate(
      PrefsCompanion(key: Value(key), value: Value(value)),
    );
  }

  Future<void> remove(String key) async {
    await (delete(prefs)..where((t) => t.key.equals(key))).go();
  }

  /// Privacy settings apply to all accounts, including those currently disabled.
  Future<bool> sendDeliveryReceiptsEnabled() async =>
      (await getString('pref_delivery_receipts')) != '0';

  Future<bool> sendReadReceiptsEnabled() async =>
      (await getString('pref_read_receipts')) != '0';

  Future<bool> sendChatStatesEnabled() async =>
      (await getString('pref_chat_states')) != '0';

  Future<void> setSendDeliveryReceipts(bool enabled) =>
      setString('pref_delivery_receipts', enabled ? '1' : '0');

  Future<void> setSendReadReceipts(bool enabled) =>
      setString('pref_read_receipts', enabled ? '1' : '0');

  Future<void> setSendChatStates(bool enabled) =>
      setString('pref_chat_states', enabled ? '1' : '0');

  static const _globalTrackKey = 'global_track';

  /// Missing or corrupt settings must never opt the user into plaintext.
  Future<Track> globalTrack() async =>
      Track.fromStored(await getString(_globalTrackKey) ?? '') ??
      Track.standard;

  Future<void> setGlobalTrack(Track track) =>
      setString(_globalTrackKey, track.stored);

  Future<(bool, bool)> callPolicy() async =>
      (await getString('calls') == '1', await getString('calls_relay') == '1');
  Future<void> setCallPolicy(bool enabled, bool relay) => transaction(() async {
    await setString('calls', enabled ? '1' : '0');
    await setString('calls_relay', relay ? '1' : '0');
  });

  Future<Socks5ProxyConfig> socks5Proxy() async {
    final host = (await getString('pref_socks5_host'))?.trim() ?? '';
    final port = int.tryParse(await getString('pref_socks5_port') ?? '');
    return Socks5ProxyConfig(
      enabled: await getString('pref_socks5_enabled') == '1',
      host: host.isEmpty ? '127.0.0.1' : host,
      port: port != null && port >= 1 && port <= 65535 ? port : 7890,
    );
  }

  Future<bool> notificationPreviewEnabled() async =>
      (await getString('pref_notification_preview')) != '0';

  Future<void> setNotificationPreviewEnabled(bool enabled) =>
      setString('pref_notification_preview', enabled ? '1' : '0');

  Future<bool> awayWhenScreenOff() async =>
      (await getString('pref_away_when_screen_off')) == '1';

  Future<void> setAwayWhenScreenOff(bool enabled) =>
      setString('pref_away_when_screen_off', enabled ? '1' : '0');

  Future<bool> pinnedStatusMessageEnabled() async =>
      (await getString('pref_pinned_status_message')) != '0';

  Future<void> setPinnedStatusMessageEnabled(bool enabled) =>
      setString('pref_pinned_status_message', enabled ? '1' : '0');

  Future<bool> dailyBackupEnabled() async =>
      (await getString('pref_daily_backup')) == '1';

  Future<void> setDailyBackupEnabled(bool enabled) =>
      setString('pref_daily_backup', enabled ? '1' : '0');

  Future<void> setSocks5Proxy(Socks5ProxyConfig value) => transaction(() async {
    await setString('pref_socks5_enabled', value.enabled ? '1' : '0');
    await setString('pref_socks5_host', value.host);
    await setString('pref_socks5_port', '${value.port}');
  });
}

PrefsDatabase? _prefsSingleton;

PrefsDatabase get appPrefs {
  final p = _prefsSingleton;
  if (p == null) throw StateError('PrefsDatabase not opened');
  return p;
}

void installAppPrefs(PrefsDatabase db) => _prefsSingleton = db;

/// Opens (and installs) the shared prefs DB. Call once from [main].
Future<PrefsDatabase> openAppPrefs() async {
  final existing = _prefsSingleton;
  if (existing != null) return existing;
  final db = PrefsDatabase(await openPrefsDatabaseConnection());
  installAppPrefs(db);
  return db;
}
