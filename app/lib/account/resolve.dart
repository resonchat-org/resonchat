// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/chat_ref.dart';
import 'package:resonchat/persistence/database.dart';

/// Resolves a provider/route key to the owning session and bare chat JID.
({AccountSession session, String jid}) resolveChatKey(String key) {
  final ref = ChatRef.tryParse(key);
  if (ref == null) {
    throw ArgumentError.value(key, 'key', 'expected a ChatRef key');
  }
  final session = accountHub.session(ref.accountId);
  if (session == null) throw StateError('unknown account ${ref.accountId}');
  return (session: session, jid: ref.jid);
}

AppDatabase dbForChatKey(String key) => resolveChatKey(key).session.db;
