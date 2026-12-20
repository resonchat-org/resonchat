// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';

/// The room we are currently in, or null.
///
/// Keyed by [ChatRef.key] so multi-account sessions use
/// the owning [XmppService], not only the primary account.
final roomStateProvider = FutureProvider.family<GroupChat?, String>((
  ref,
  chatKey,
) async {
  // Re-reads when the occupant stream fires, so a new arrival shows up without
  // anything having to invalidate this.
  ref.watch(roomOccupantsProvider(chatKey));
  final r = resolveChatKey(chatKey);
  // Single local-first entry: members UI and read rings share this path.
  return r.session.xmpp.roomChatForDisplay(r.jid);
});

/// Occupants of the room for [chatKey], updated as presence arrives.
final roomOccupantsProvider = StreamProvider.family<List<Occupant>, String>((
  ref,
  chatKey,
) {
  final r = resolveChatKey(chatKey);
  return r.session.xmpp
      .roomOccupants(r.jid)
      .map((chat) => chat?.occupants ?? const []);
});
