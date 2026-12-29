// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/legacy.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';

bool get isDesktopSendShortcutHost => AppLayout.isDesktop;

final stickersAsImagesProvider = _toggle('pref_stickers_as_images');
final sendWithEnterProvider = _toggle('pref_send_with_enter');
final showThreadFeatureProvider = _toggle('pref_show_thread_feature');
final followThreadInChannelProvider = _toggle('pref_follow_thread_in_channel');

StateNotifierProvider<ChatToggle, bool> _toggle(String key) =>
    StateNotifierProvider(
      (ref) => ChatToggle(ref.watch(prefsDatabaseProvider), key),
    );

/// These switches default to off. A change made during the initial
/// database read takes precedence over that snapshot.
class ChatToggle extends StateNotifier<bool> {
  ChatToggle(this._db, this._key) : super(false) {
    _load();
  }

  final PrefsDatabase _db;
  final String _key;
  final _writes = Lock();
  bool _edited = false;

  Future<void> _load() async {
    try {
      final value = await _db.getString(_key);
      if (mounted && !_edited) state = value == '1';
    } catch (_) {
      // Keep the default when the initial snapshot is unavailable.
    }
  }

  Future<void> setEnabled(bool enabled) => _writes.synchronized(() async {
    await _db.setString(_key, enabled ? '1' : '0');
    _edited = true;
    if (mounted) state = enabled;
  });
}
