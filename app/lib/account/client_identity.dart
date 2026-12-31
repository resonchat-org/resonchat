// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:uuid/uuid.dart';

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/platform/app_version.dart';

/// Per-account presentation only. Never derive a public label from an account
/// id, cryptographic device id or hardware identifier.
class ClientIdentity {
  bool shareApp = false;
  bool shareOs = false;
  String? get os => shareApp && shareOs ? systemFamily : null;
  String? get app => shareApp ? 'ResonChat' : null;
  String get capsNode => shareApp
      ? 'https://resonchat.org'
      : 'urn:uuid:d2a03b75-6880-46bb-a59f-e8075575755f';

  String resource(String suffix) => shareApp ? '$app.$suffix' : suffix;
  String deviceName(String suffix) {
    if (!shareApp) return 'Device $suffix';
    final base = resource(suffix);
    return os == null ? base : '$base on $os';
  }

  static Future<String> suffix(AccountDatabase db) => db.transaction(() async {
    const key = 'client_suffix';
    final old = await db.metadataDao.metaValue(key);
    if (old != null && RegExp(r'^[0-9a-f]{8}$').hasMatch(old)) return old;
    final value = const Uuid().v4().substring(0, 8);
    await db.metadataDao.setMetaValue(key, value);
    return value;
  });
}
