// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// Resolves a provider/route key to the owning session and bare chat JID.
({XmppSession session, String jid}) resolveChatKey(String key) {
  final ref = ChatRef.tryParse(key);
  if (ref == null) {
    throw ArgumentError.value(key, 'key', 'expected a ChatRef key');
  }
  final session = accountHub.xmppSession(ref.accountId);
  if (session == null) throw StateError('unknown account ${ref.accountId}');
  return (session: session, jid: ref.conversationId);
}
