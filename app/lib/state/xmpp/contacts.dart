// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/protocols/xmpp/contacts.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';

final rosterReadyProvider = StreamProvider.autoDispose.family<bool, String>((
  ref,
  accountId,
) {
  final session = ref.watch(accountSessionProvider(accountId));
  return session is XmppSession
      ? session.contacts.watchRosterReady()
      : Stream.value(false);
});

/// A note to self has no subscription relationship. For other peers, roster
/// membership and presence subscriptions are independent.
final contactStateProvider = StreamProvider.autoDispose
    .family<ContactState?, String>((ref, chatKey) {
      final chat = ChatRef.tryParse(chatKey)!;
      final session = ref.watch(accountSessionProvider(chat.accountId));
      return session is XmppSession
          ? session.contacts.watchContactState(chat.conversationId)
          : Stream.value(null);
    });

/// Bare JIDs blocked for [accountId] (XEP-0191 is per-account / per-server).
///
/// Read from that account's store rather than the in-memory copy: this is what
/// the UI draws, and the store is what survives a restart.
final blockedJidsProvider = FutureProvider.autoDispose
    .family<Set<String>, String>((ref, accountId) async {
      ref.watch(blockRevisionProvider);
      final session = ref.watch(accountSessionProvider(accountId));
      if (session is! XmppSession) return const {};
      return session.contacts.blockedJids();
    });

/// Bumped whenever the block list changes.
final blockRevisionProvider = StateProvider<int>((ref) => 0);

/// True when the peer for [chatKey] (or bare JID) is blocked on that account.
final isBlockedProvider = Provider.family<bool, String>((ref, chatKey) {
  ref.watch(blockRevisionProvider);
  final r = resolveChatKey(chatKey);
  return r.session.contacts.isBlocked(r.jid);
});

/// Blocks or unblocks the peer for [chatKey], on the owning session.
Future<void> toggleBlocked(
  String chatKey, {
  required bool currentlyBlocked,
}) async {
  final r = resolveChatKey(chatKey);
  await r.session.contacts.setBlocked(r.jid, !currentlyBlocked);
}
