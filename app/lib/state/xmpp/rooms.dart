// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

/// The saved roster followed by live members, subject and permissions.
final roomStateProvider = StreamProvider.autoDispose.family<GroupChat?, String>(
  (ref, chatKey) {
    final chat = ChatRef.tryParse(chatKey)!;
    final session = ref.watch(accountSessionProvider(chat.accountId));
    if (session is! XmppSession) return Stream.value(null);
    return session.xmpp.membership.occupants(chat.conversationId);
  },
);
