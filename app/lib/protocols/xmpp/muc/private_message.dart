// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/generated/app_localizations.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

extension PrivateRoute on RoomRecipient {
  String encode() =>
      jsonEncode({'room': room, 'nick': nick, 'identity': identity});

  bool get verified => nick.trim().isNotEmpty && identity.isNotEmpty;
  JID get address => JID.fromString(room).withResource(nick);
}

RoomRecipient? decodeRecipient(String room, String route) {
  if (route.isEmpty || route == publicRoomRoute) return null;
  try {
    if (jsonDecode(route)
        case {
          'room': final String storedRoom,
          'nick': final String nick,
          'identity': final String identity,
        }
        when storedRoom == room) {
      return (room: room, nick: nick, identity: identity);
    }
  } on FormatException {
    // A damaged private route must not become a broadcast.
  }
  return (room: room, nick: '', identity: '');
}

extension StoredRoomRoute on Message {
  RoomRecipient? get privateRecipient => decodeRecipient(chatJid, mucRoute);
}

enum RoomSendFailure implements SubmissionFailure {
  recipient,
  encryption;

  @override
  String label(AppLocalizations l) => switch (this) {
    recipient => l.privateRecipientUnavailable,
    encryption => l.privateMessageEncryptionUnavailable,
  };
}

/// Resolve from the original row even when a caller has no composer state.
/// The queue repeats the same check. Conflicting, deleted, duplicate and
/// legacy targets fail closed; a selected PM never changes the quoted peer.
Future<RoomRecipient?> resolveRoomRecipient(
  AccountDatabase db,
  String room, {
  required bool group,
  required RoomRecipient? selected,
  String? replyId,
}) async {
  if (selected != null &&
      (!group || selected.room != room || !selected.verified)) {
    throw RoomSendFailure.recipient;
  }
  if (!group || replyId == null) return selected;
  final row = await db.messagesDao.messageWithStanzaId(room, replyId);
  if (row == null || row.retracted) throw RoomSendFailure.recipient;
  if (row.publicRoomMessage) return selected;
  final original = row.privateRecipient;
  if (original == null ||
      !original.verified ||
      (selected != null && selected != original)) {
    throw RoomSendFailure.recipient;
  }
  if (Track.fromStored(row.encMode.split(':').first) != Track.none) {
    throw RoomSendFailure.encryption;
  }
  return original;
}
