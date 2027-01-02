// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/chat_background.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';

final globalWallpaperProvider =
    AsyncNotifierProvider<WallpaperPreferences, ChatAppearance?>(
      WallpaperPreferences.new,
    );

final wallpaperBytesProvider = FutureProvider.autoDispose
    .family<Uint8List?, String>((ref, key) => readChatBackground(key));

class WallpaperPreferences extends AsyncNotifier<ChatAppearance?> {
  bool _saving = false;

  @override
  Future<ChatAppearance?> build() async {
    final raw = await ref
        .watch(globalDatabaseProvider)
        .preferencesDao
        .getString(prefChatWallpaperKey);
    return raw == null ? null : ChatAppearance.fromPreference(raw);
  }

  Future<void> save(ChatAppearance next, {WallpaperImage? replacement}) async {
    // Do not let a second editor reuse a slot while it is being written or
    // retired. An unread preference is not the same as an empty one.
    if (_saving || state.isLoading || state is! AsyncData<ChatAppearance?>) {
      throw StateError('Wallpaper is not ready');
    }
    final current = state.value ?? const ChatAppearance();
    final oldKey = current.imageKey;
    final key = next.imageKey;
    if ((next.wallpaper == Wallpaper.custom && key == null) ||
        (replacement == null && key != null && key != oldKey) ||
        (replacement != null && next.imageSlot != current.replacementSlot)) {
      throw StateError('Invalid wallpaper image slot');
    }
    final prefs = ref.read(globalDatabaseProvider).preferencesDao;
    _saving = true;
    try {
      // Publish only after the inactive slot is durable. Even plain/reset
      // must store a value: absence is reserved for legacy conversations.
      try {
        if (replacement != null) await writeChatBackground(key!, replacement);
        await prefs.setString(prefChatWallpaperKey, next.toPreference());
      } catch (_) {
        if (replacement != null) await deleteChatBackground(key!);
        rethrow;
      }
      if (ref.mounted) {
        if (replacement != null) ref.invalidate(wallpaperBytesProvider(key!));
        state = AsyncData(next);
      }
      if (oldKey != null && oldKey != key) await deleteChatBackground(oldKey);
    } finally {
      _saving = false;
    }
  }
}
