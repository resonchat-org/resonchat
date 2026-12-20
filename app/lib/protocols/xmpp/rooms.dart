// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:moxxmpp/moxxmpp.dart' show MUCError;

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_create.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

class XmppRooms {
  XmppRooms(this.session);
  final XmppSession session;
  ChatRef refFor(String id) =>
      ChatRef(accountId: session.account.id, conversationId: id);

  Future<MUCError?> join(String jid, String nick, {String? title}) async {
    final xmpp = session.xmpp;
    final failure = await xmpp.joinGroupChat(jid, nick);
    if (failure != null) return failure;
    final features = await xmpp.queryRoomFeatures(jid);
    final encryptable = isPrivateAndNonAnonymous(features);
    await xmpp.refreshRoomMembership(
      jid,
      privateNonAnonymous: encryptable,
      nonAnonymous: isNonAnonymousRoom(features),
    );
    await _save(jid, nick, title, encryptable);
    return null;
  }

  Future<CreateRoomResult> createGroup(String name, List<String> invitees) =>
      _created(
        session.xmpp.createPrivateGroupChat(name: name, inviteeJids: invitees),
      );

  Future<CreateRoomResult> createChannel(String name, String address) =>
      _created(session.xmpp.createPublicChannel(roomJid: address, name: name));

  Future<CreateRoomResult> _created(Future<CreateRoomResult> operation) async {
    final result = await operation;
    if (result.ok) {
      await _save(
        result.roomJid!,
        result.nick,
        result.title,
        result.privateNonAnonymous,
      );
    }
    return result;
  }

  Future<String?> suggestAddress() async {
    final host = await session.xmpp.discoverMucServiceHost();
    if (host == null) return null;
    return '${pronounceableRoomLocalpart()}@$host';
  }

  Future<Map<String, String>> invitees() async => {
    for (final row in await session.db.allRosterEntries())
      if (const {'both', 'from', 'to'}.contains(row.subscription))
        row.jid: row.name.trim().isEmpty ? row.jid : row.name.trim(),
  };

  /// Joined MUCs are stored as conversations and bookmarks, never contacts.
  Future<void> _save(
    String jid,
    String? nick,
    String? name,
    bool encryptable,
  ) async {
    await session.db.upsertChat(
      jid,
      isGroup: true,
      mucNick: nick,
      title: name ?? jid,
      mucPrivateNonAnonymous: encryptable,
    );
    await session.xmpp.removeFromRosterIfPresent(jid);
    unawaited(
      session.xmpp.publishConferenceBookmark(
        roomJid: jid,
        name: name,
        nick: nick,
      ),
    );
  }
}
