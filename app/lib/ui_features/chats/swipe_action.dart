// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/persistence/prefs_database.dart';

/// The single action revealed by swiping a chat row to the left.
///
/// Mirrors Nagram/Telegram's configurable swipe gesture: long-press opens the
/// full action sheet, while a swipe stays predictable and easy to hit on a
/// phone.
enum ChatSwipeAction { archive, pin, read, mute }

const String prefChatSwipeActionKey = 'pref_chat_swipe_action';

ChatSwipeAction _parseChatSwipeAction(String? raw) =>
    ChatSwipeAction.values.where((action) => action.name == raw).firstOrNull ??
    ChatSwipeAction.archive;

Future<ChatSwipeAction> loadChatSwipeAction([PrefsDatabase? prefs]) async {
  try {
    final db = prefs ?? appPrefs;
    return _parseChatSwipeAction(await db.getString(prefChatSwipeActionKey));
  } catch (_) {
    return ChatSwipeAction.archive;
  }
}

Future<void> saveChatSwipeAction(
  ChatSwipeAction action, [
  PrefsDatabase? prefs,
]) async {
  final db = prefs ?? appPrefs;
  await db.setString(prefChatSwipeActionKey, action.name);
}

final chatSwipeActionProvider = FutureProvider<ChatSwipeAction>(
  (ref) => loadChatSwipeAction(),
);
