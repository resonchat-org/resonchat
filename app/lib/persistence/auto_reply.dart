// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/persistence/prefs_database.dart';

const autoReplyPrefKey = 'pref_auto_reply';

Future<AutoReplyConfig> loadAutoReply([PrefsDatabase? prefs]) async {
  final raw = await (prefs ?? appPrefs).getString(autoReplyPrefKey);
  if (raw == null || raw.isEmpty) return AutoReplyConfig.empty;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return AutoReplyConfig.empty;
    final enabled = decoded['enabled'] == true;
    final rules = <AutoReplyRule>[];
    final list = decoded['rules'];
    if (list is List) {
      for (final item in list) {
        final rule = AutoReplyRule.fromJson(item);
        if (rule != null) rules.add(rule);
      }
    }
    return AutoReplyConfig(enabled: enabled, rules: rules);
  } catch (_) {
    return AutoReplyConfig.empty;
  }
}

Future<void> saveAutoReply(AutoReplyConfig config, {PrefsDatabase? prefs}) {
  return (prefs ?? appPrefs).setString(
    autoReplyPrefKey,
    jsonEncode(config.toJson()),
  );
}
