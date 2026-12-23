// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

/// Subscription state of one contact, and whether it is mutual.
///
/// Delivery is not just crypto: servers commonly refuse stanzas that are not
/// inside a mutual subscription, so the UI has to be able to say so instead
/// of leaving the user wondering why nothing arrives.
final contactStateProvider = FutureProvider.family<ContactState, String>((
  ref,
  chatKey,
) async {
  ref.watch(accountHubProvider);
  ref.watch(rosterProvider);
  final r = resolveChatKey(chatKey);
  final row = await r.session.db.rosterEntry(r.jid);
  return ContactState(
    subscription: row?.subscription ?? 'none',
    asked: (row?.ask ?? '').isNotEmpty,
    inRoster: row != null,
    groups: row?.groups ?? '',
  );
});

/// The subset of RFC 6121 subscription state the UI acts on.
class ContactState {
  const ContactState({
    required this.subscription,
    required this.asked,
    this.inRoster = false,
    this.groups = '',
  });

  /// `none`, `to`, `from` or `both`.
  final String subscription;

  /// True when we have asked them and are waiting.
  final bool asked;

  /// A roster row exists. Subscription `none` can still be a contact.
  final bool inRoster;
  final String groups;

  bool get isMutual => subscription == 'both';
}

/// Bare JIDs blocked for [accountId] (XEP-0191 is per-account / per-server).
///
/// Read from that account's store rather than the in-memory copy: this is what
/// the UI draws, and the store is what survives a restart.
final blockedJidsProvider = FutureProvider.family<Set<String>, String>((
  ref,
  accountId,
) async {
  ref.watch(blockRevisionProvider);
  ref.watch(accountHubProvider);
  final session = accountHub.xmppSession(accountId);
  if (session == null) return const {};
  return session.db.blockedJids();
});

/// Bumped whenever the block list changes.
final blockRevisionProvider = StateProvider<int>((ref) => 0);

/// True when the peer for [chatKey] (or bare JID) is blocked on that account.
final isBlockedProvider = Provider.family<bool, String>((ref, chatKey) {
  ref.watch(blockRevisionProvider);
  final r = resolveChatKey(chatKey);
  return r.session.xmpp.blockedJids.contains(r.jid);
});

/// Blocks or unblocks the peer for [chatKey], on the owning session.
Future<void> toggleBlocked(
  String chatKey, {
  required bool currentlyBlocked,
}) async {
  final r = resolveChatKey(chatKey);
  final db = r.session.db;
  final xmpp = r.session.xmpp;
  final jid = r.jid;
  if (currentlyBlocked) {
    await unblockContact(xmpp, db, jid);
  } else {
    await blockContact(xmpp, db, jid);
  }
  await r.session.refreshBlockedContacts();
}
