// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:drift/drift.dart';

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/net/socks5_config.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

extension StatusPreference on StatusSharing {
  Future<bool> read(GlobalDatabase prefs) => prefs.preferencesDao.readBool(
    key,
    defaultValue: defaultValue,
    strictDefaultValue: strictDefaultValue,
  );

  Future<void> write(GlobalDatabase prefs, bool enabled) =>
      prefs.preferencesDao.setString(key, enabled ? '1' : '0');
}

enum StrangerMessages { review, allow, ignore }

enum StrangerSetting { invites, calls, alerts }

class PreferencesDao extends DatabaseAccessor<GlobalDatabase> {
  PreferencesDao(super.db);

  static const _strictKey = 'strict_security';
  Future<bool> strictSecurity() async => await getString(_strictKey) == '1';
  Future<void> setStrictSecurity(bool enabled) =>
      setString(_strictKey, enabled ? '1' : '0');

  /// Explicit choices survive mode changes. Unaffected settings cost one read.
  Future<T> readSetting<T extends Object>(
    String key, {
    required T? Function(String) decode,
    required T defaultValue,
    T? strictDefaultValue,
  }) async {
    final raw = await getString(key);
    final stored = raw == null ? null : decode(raw);
    if (stored != null) return stored;
    if (strictDefaultValue != null && await strictSecurity()) {
      return strictDefaultValue;
    }
    return defaultValue;
  }

  Future<bool> readBool(
    String key, {
    required bool defaultValue,
    bool? strictDefaultValue,
  }) => readSetting(
    key,
    decode: (value) => value == '1',
    defaultValue: defaultValue,
    strictDefaultValue: strictDefaultValue,
  );

  Future<StrangerMessages> strangerMessages() async {
    final value = await getString('stranger_messages');
    return StrangerMessages.values.where((v) => v.name == value).firstOrNull ??
        StrangerMessages.review;
  }

  Future<void> setStrangerMessages(StrangerMessages value) =>
      setString('stranger_messages', value.name);
  Future<void> setStrangerSetting(StrangerSetting setting, bool enabled) =>
      setString('stranger_${setting.name}', enabled ? '1' : '0');

  Future<int?> lockDelay() async =>
      int.tryParse(await getString('lock_delay') ?? '');
  Future<void> setLockDelay(int seconds) => setString('lock_delay', '$seconds');

  Future<bool> strangerInvites() async =>
      await getString('stranger_invites') != '0';
  Future<bool> strangerCalls() async =>
      await getString('stranger_calls') == '1';
  Future<bool> strangerAlerts() async =>
      await getString('stranger_alerts') == '1';
  Stream<Object?> watchStrangerPolicy() => (select(
    attachedDatabase.prefs,
  )..where((p) => p.key.like('stranger_%'))).watch();
  Future<int> cacheLimitMb() async {
    final limit = int.tryParse(await getString('cache_limit_mb') ?? '');
    return limit != null && limit > 0 && limit <= maxCacheLimitMb
        ? limit
        : defaultCacheLimitMb;
  }

  Future<void> setCacheLimitMb(int limit) {
    RangeError.checkValueInInterval(limit, 1, maxCacheLimitMb);
    return setString('cache_limit_mb', '$limit');
  }

  Future<String?> getString(String key) async {
    final row = await (select(
      attachedDatabase.prefs,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setString(String key, String value) async {
    await into(attachedDatabase.prefs).insertOnConflictUpdate(
      PrefsCompanion(key: Value(key), value: Value(value)),
    );
  }

  Future<void> remove(String key) async {
    await (delete(
      attachedDatabase.prefs,
    )..where((t) => t.key.equals(key))).go();
  }

  static const _globalTrackKey = 'global_track';

  /// Distinguish an explicit OMEMO choice from the initial fallback.
  Future<Track?> storedGlobalTrack() async =>
      Track.fromStored(await getString(_globalTrackKey) ?? '');

  /// Missing or corrupt settings must never opt the user into plaintext.
  Future<Track> globalTrack() async => await storedGlobalTrack() ?? Track.omemo;

  Future<void> setGlobalTrack(Track track) =>
      setString(_globalTrackKey, track.stored);

  Future<(bool, bool)> callPolicy() => transaction(
    () async => (
      await readBool('calls', defaultValue: true, strictDefaultValue: false),
      await getString('calls_relay') == '1',
    ),
  );
  Future<void> setCallPolicy(bool enabled, bool relay) => transaction(() async {
    await setString('calls', enabled ? '1' : '0');
    await setString('calls_relay', relay ? '1' : '0');
  });

  Future<Socks5ProxyConfig> socks5Proxy() => transaction(() async {
    final host = (await getString('pref_socks5_host'))?.trim() ?? '';
    final port = int.tryParse(await getString('pref_socks5_port') ?? '');
    return Socks5ProxyConfig(
      enabled: await getString('pref_socks5_enabled') == '1',
      host: host.isEmpty ? '127.0.0.1' : host,
      port: port != null && port >= 1 && port <= 65535 ? port : 7890,
    );
  });

  Future<bool> androidNotificationPromptShown() async =>
      (await getString('android_notification_prompt_shown')) == '1';

  Future<void> markAndroidNotificationPromptShown() =>
      setString('android_notification_prompt_shown', '1');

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

  Future<void> setSocks5Proxy(Socks5ProxyConfig value) => transaction(() async {
    await setString('pref_socks5_enabled', value.enabled ? '1' : '0');
    await setString('pref_socks5_host', value.host);
    await setString('pref_socks5_port', '${value.port}');
  });
  static const String _syncModeKey = 'pref_history_sync_mode';
  static const String _syncCountKey = 'pref_history_sync_count';
  static const String _syncDaysKey = 'pref_history_sync_days';

  Future<({String? mode, String? count, String? days})> historySync() =>
      transaction(
        () async => (
          mode: await getString(_syncModeKey),
          count: await getString(_syncCountKey),
          days: await getString(_syncDaysKey),
        ),
      );

  Future<void> setHistorySync({
    required String mode,
    required int count,
    required int days,
  }) => transaction(() async {
    await setString(_syncModeKey, mode);
    await setString(_syncCountKey, '$count');
    await setString(_syncDaysKey, '$days');
  });
}
