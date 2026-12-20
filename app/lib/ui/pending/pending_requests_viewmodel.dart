// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Answer a contact subscription or a room invitation. The page keeps the
// nickname dialog and opens the chat after a successful join.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/xmpp/contacts.dart';

final pendingRequestsViewModelProvider =
    NotifierProvider<PendingRequestsViewModel, void>(
      PendingRequestsViewModel.new,
    );

class PendingRequestsViewModel extends Notifier<void> {
  @override
  void build() {}

  Future<void> cancelOutgoing(ContactRequest request) async {
    final owner = accountHub.xmppSession(request.account.id);
    if (owner == null) return;
    owner.xmpp.resolveOutgoingRequest(JID.fromString(request.userId));
    await owner.db.resolveRequest(request.userId, outgoing: true);
  }

  Future<void> answerSubscription(
    ContactRequest request, {
    required bool accept,
  }) async {
    final jid = JID.fromString(request.userId);
    final owner = accountHub.xmppSession(request.account.id);
    if (owner == null) return;
    final xmpp = owner.xmpp;
    if (accept) {
      await xmpp.acceptSubscription(jid);
    } else {
      await xmpp.rejectSubscription(jid);
    }
    xmpp.resolveIncomingRequest(jid);
    await owner.db.resolveRequest(request.userId, outgoing: false);
  }

  /// Decline and block (Gajim subscription menu "Block").
  Future<void> blockSubscription(ContactRequest request) async {
    final owner = accountHub.xmppSession(request.account.id);
    if (owner == null) return;
    final xmpp = owner.xmpp;
    final db = owner.db;
    await blockContact(xmpp, db, request.userId);
    xmpp.blockedJids = await db.blockedJids();
    ref.read(blockRevisionProvider.notifier).state =
        ref.read(blockRevisionProvider) + 1;
  }

  Future<void> declineInvite(GroupInvitation invite) async {
    await accountHub.session(invite.account.id)?.contacts.declineInvite(invite);
  }

  Future<AcceptInviteResult?> acceptInvite(
    GroupInvitation invite, {
    required String nick,
  }) async {
    final owner = accountHub.session(invite.account.id);
    if (owner == null) return null;
    return owner.contacts.acceptInvite(invite, nick: nick);
  }
}
