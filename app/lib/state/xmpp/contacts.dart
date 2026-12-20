// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/roster/last_seen.dart';
import 'package:resonchat/protocols/xmpp/roster/presence_store.dart';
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
  );
});

/// The subset of RFC 6121 subscription state the UI acts on.
class ContactState {
  const ContactState({
    required this.subscription,
    required this.asked,
    this.inRoster = false,
  });

  /// `none`, `to`, `from` or `both`.
  final String subscription;

  /// True when we have asked them and are waiting.
  final bool asked;

  /// A roster row exists. Subscription `none` can still be a contact.
  final bool inRoster;

  bool get isMutual => subscription == 'both';
}

/// Aggregated RFC 6121 presence for a 1:1 chat (null = offline / unknown).
final contactPresenceProvider = StreamProvider.family<ContactPresence?, String>(
  (ref, chatKey) async* {
    final chat = ChatRef.tryParse(chatKey)!;
    final session = ref.watch(accountSessionProvider(chat.accountId));
    if (session is! XmppSession) {
      yield null;
      return;
    }
    final xmpp = session.xmpp;
    yield xmpp.presence.of(chat.conversationId);
    await for (final _ in xmpp.presenceChanges) {
      yield xmpp.presence.of(chat.conversationId);
    }
  },
);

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
  WidgetRef ref,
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
  // Both writes happened; re-read rather than guessing, because a server push
  // can arrive in between and the tile has to show what is actually enforced.
  xmpp.blockedJids = await db.blockedJids();
  ref.read(blockRevisionProvider.notifier).state =
      ref.read(blockRevisionProvider) + 1;
}

final contactStatusProvider =
    Provider.family<String, (String, AppLocalizations)>((ref, args) {
      final (key, l10n) = args;
      final presence = ref.watch(contactPresenceProvider(key)).value;
      final label = presenceLabel(l10n, presence?.show);
      final seen = lastSeenLine(l10n, presence?.idleSince);
      return seen == null ? label : '$label ($seen)';
    });

/// True while the peer is composing in this chat (XEP-0085), for the chat
/// list preview even when the chat page is not open.
final contactTypingProvider = StreamProvider.autoDispose.family<bool, String>((
  ref,
  chatKey,
) async* {
  final chat = ChatRef.tryParse(chatKey);
  if (chat == null) {
    yield false;
    return;
  }
  final session = ref.watch(accountSessionProvider(chat.accountId));
  if (session is! XmppSession) {
    yield false;
    return;
  }
  final xmpp = session.xmpp;
  final bare = chat.conversationId.toLowerCase();
  yield xmpp.typingStateFor(bare) == TypingState.composing;
  await for (final event in xmpp.typingStates) {
    if (event.from.toBare().toString().toLowerCase() == bare) {
      yield event.state == TypingState.composing;
    }
  }
});

/// Global pref: pinned status banner at the top of 1:1 chats.
final pinnedStatusEnabledProvider = FutureProvider<bool>((ref) async {
  try {
    return await appPrefs.pinnedStatusMessageEnabled();
  } catch (_) {
    return true;
  }
});
