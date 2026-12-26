// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Who has read a message in a private non-anonymous room.
//
// Conversations `DisplayedManager` only keeps a read-by marker when the room
// is members-only and non-anonymous, and only for occupants who have a real
// JID and rank at least member. The denominator of "everyone" is that same
// set, minus our own account.

import 'dart:convert';

import 'package:resonchat/protocols/xmpp/muc/muc.dart';

/// JSON array of bare real JIDs stored on [Message.readBy].
Set<String> decodeReadBy(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return {};
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! List) return {};
    return {
      for (final item in decoded)
        if (item is String && item.trim().isNotEmpty) item.trim().toLowerCase(),
    };
  } on FormatException {
    return {};
  }
}

String encodeReadBy(Set<String> jids) => jsonEncode(jids.toList()..sort());

/// A receipt identifies a real bare JID, even for multiple room nicknames.
Map<String, Occupant> groupReadMembers({
  required List<Occupant> occupants,
  required String selfNick,
  required String? selfBareJid,
}) {
  final self = selfBareJid?.trim().toLowerCase() ?? '';
  final nick = selfNick.trim();
  final members = <String, Occupant>{};
  for (final occupant in occupants) {
    if (!occupant.isMemberOrAbove) continue;
    final jid = occupant.realJid?.trim().toLowerCase() ?? '';
    if (!jid.contains('@') || jid == self) continue;
    if (nick.isNotEmpty && occupant.nick == nick) continue;
    members.putIfAbsent(jid, () => occupant);
  }
  return members;
}
