// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Answer a contact subscription or a room invitation. The page keeps the
// nickname dialog and opens the chat after a successful join.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/pending.dart';

final pendingRequestsViewModelProvider =
    NotifierProvider<PendingRequestsViewModel, void>(
      PendingRequestsViewModel.new,
    );

class PendingRequestsViewModel extends Notifier<void> {
  @override
  void build() {}

  Future<void> answerMessage(
    MessageRequest request, {
    required bool accept,
  }) async {
    await request.session.conversations.answerMessage(
      request.chat.jid,
      accept: accept,
    );
  }

  XmppSession _owner(ContactRequest request) =>
      accountHub.xmppSession(request.account.id) ??
      (throw StateError('Contact request account unavailable'));

  Future<void> cancelOutgoing(ContactRequest request) async {
    final owner = _owner(request);
    await owner.contacts.cancelSubscription(request.userId);
  }

  Future<void> answerSubscription(
    ContactRequest request, {
    required bool accept,
  }) async {
    await _owner(request).contacts
        .answerSubscription(request.userId, accept: accept);
  }

  /// Decline and block (Gajim subscription menu "Block").
  Future<void> blockSubscription(ContactRequest request) async {
    final owner = _owner(request);
    await owner.contacts.setBlocked(request.userId, true);
  }

  Future<void> declineInvite(GroupInvitation invite) async {
    final owner = accountHub.session(invite.account.id);
    if (owner == null) throw StateError('Invitation account unavailable');
    await owner.contacts.declineInvite(invite);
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
