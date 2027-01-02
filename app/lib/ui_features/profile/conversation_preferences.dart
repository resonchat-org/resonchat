// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/state/providers.dart';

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
