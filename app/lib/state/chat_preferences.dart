// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/legacy.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';

final automaticLinkPreviewsProvider = _toggle(
  'pref_auto_link_previews',
  defaultEnabled: true,
  strictDefaultValue: false,
);
final stickersAsImagesProvider = _toggle('pref_stickers_as_images');
final sendWithEnterProvider = _toggle('pref_send_with_enter');
final showThreadFeatureProvider = _toggle('pref_show_thread_feature');
final followThreadInChannelProvider = _toggle('pref_follow_thread_in_channel');

StateNotifierProvider<ChatToggle, bool> _toggle(
  String key, {
  bool defaultEnabled = false,
  bool? strictDefaultValue,
}) => StateNotifierProvider(
  (ref) => ChatToggle(
    ref.watch(globalDatabaseProvider).preferencesDao,
    key,
    defaultEnabled: defaultEnabled,
    strictDefaultValue: strictDefaultValue,
  ),
);

/// Stay off until preferences load. A change made during the initial
/// database read takes precedence over that snapshot.
class ChatToggle extends StateNotifier<bool> {
  final bool defaultEnabled;
  final bool? strictDefaultValue;
  ChatToggle(
    this._db,
    this._key, {
    this.defaultEnabled = false,
    this.strictDefaultValue,
  }) : super(false) {
    _load();
  }

  final PreferencesDao _db;
  final String _key;
  final _writes = Lock();
  bool _edited = false;

  Future<void> _load() async {
    try {
      final value = await _db.readBool(
        _key,
        defaultValue: defaultEnabled,
        strictDefaultValue: strictDefaultValue,
      );
      if (mounted && !_edited) {
        state = value;
      }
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
