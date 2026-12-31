// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';

/// How [chatKey] looks: wallpaper, bubble shape, accent.
final chatAppearanceProvider = FutureProvider.autoDispose
    .family<ChatAppearance, String>((ref, chatKey) async {
      final chat = await ref.watch(chatProvider(chatKey).future);
      return chat == null
          ? const ChatAppearance()
          : ChatAppearance.decode(chat.appearance);
    });

/// Stores [raw] as the display name for [chatKey].
///
/// Blank clears it. A name [LocalNickname] refuses is not written, and the
/// caller is told so it can explain why. A roster sync does not touch this
/// column: the display name outranks the roster name and the room name.
Future<bool> setConversationDisplayName(
  WidgetRef ref,
  String chatKey,
  String raw,
) async {
  final nick = LocalNickname.tryParse(raw);
  if (nick == null && raw.trim().isNotEmpty) return false;
  final r = localChat(chatKey);
  await r.db.conversationsDao.setLocalNickname(r.id, nick);
  if (ref.context.mounted) ref.read(chatRowRevisionProvider.notifier).state++;
  return true;
}

/// Stores [appearance] for [chatKey], or clears it when null.
Future<void> setChatAppearance(
  WidgetRef ref,
  String chatKey,
  ChatAppearance? appearance,
) async {
  final r = localChat(chatKey);
  await r.db.conversationsDao.setChatAppearance(r.id, appearance?.encode());
  if (ref.context.mounted) ref.read(chatRowRevisionProvider.notifier).state++;
}

/// Auto-translate target language for one conversation.
final chatAutoTranslateProvider = FutureProvider.autoDispose
    .family<ChatAutoTranslate, String>((ref, chatKey) async {
      final r = localChat(chatKey);
      final stored = await r.db.translationsDao.chatAutoTranslate(r.id);
      return ChatAutoTranslate(lang: stored);
    });

/// Stores [setting] for [chatKey]. [ChatAutoTranslate.off] clears it.
Future<void> setChatAutoTranslateSetting(
  WidgetRef ref,
  String chatKey,
  ChatAutoTranslate setting,
) async {
  final r = localChat(chatKey);
  await r.db.translationsDao.setChatAutoTranslate(
    chatJid: r.id,
    lang: setting.lang,
  );
  if (ref.context.mounted) ref.invalidate(chatAutoTranslateProvider(chatKey));
}
