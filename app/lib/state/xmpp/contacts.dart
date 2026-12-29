// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

final rosterReadyProvider = StreamProvider.autoDispose.family<bool, String>((
  ref,
  accountId,
) {
  final session = ref.watch(accountSessionProvider(accountId));
  return session is XmppSession
      ? session.db.watchRosterReady()
      : Stream.value(false);
});

/// A note to self has no subscription relationship. For other peers, roster
/// membership and presence subscriptions are independent.
final contactStateProvider = StreamProvider.autoDispose
    .family<ContactState?, String>((ref, chatKey) {
      final chat = ChatRef.tryParse(chatKey)!;
      final session = ref.watch(accountSessionProvider(chat.accountId));
      final peer = XmppConfig.normalize(chat.conversationId);
      if (session is! XmppSession || peer == session.account.userId) {
        return Stream.value(null);
      }
      // The Contacts tab preserves the server's spelling. A chat can have a
      // different case or include a resource, even for the same roster item.
      return session.db
          .watchContacts()
          .map(
            (rows) => rows
                .where((r) => XmppConfig.normalize(r.jid) == peer)
                .firstOrNull,
          )
          .distinct()
          .map(
            (row) => ContactState(
              subscription: row?.subscription ?? 'none',
              asked: (row?.ask ?? '').isNotEmpty,
              inRoster: row != null,
              groups: row?.groups ?? '',
            ),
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
  bool get canRequestPresence =>
      !asked && (subscription == 'none' || subscription == 'from');
}

/// Bare JIDs blocked for [accountId] (XEP-0191 is per-account / per-server).
///
/// Read from that account's store rather than the in-memory copy: this is what
/// the UI draws, and the store is what survives a restart.
final blockedJidsProvider = FutureProvider.autoDispose
    .family<Set<String>, String>((ref, accountId) async {
      ref.watch(blockRevisionProvider);
      final session = ref.watch(accountSessionProvider(accountId));
      if (session is! XmppSession) return const {};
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
