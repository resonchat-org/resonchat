// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/unread_total.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/call_history.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// The hub changes in place. Rebuilding a Provider with the same instance
/// suppresses updates, leaving listeners attached to a disabled session.
final accountHubProvider = Provider<AccountHub>((ref) {
  final hub = accountHub;
  void onChange() => ref.notifyListeners();
  hub.addListener(onChange);
  ref.onDispose(() => hub.removeListener(onChange));
  return hub;
});

/// Rebuild merged streams only when accounts change. A status update during
/// restoration must not cancel a stream before its first snapshot arrives.
final activeSessionsProvider = Provider<List<AccountSession>>((ref) {
  ref.watch(accountHubProvider.select((hub) => hub.sessionRevision));
  return ref.read(accountHubProvider).sessions.toList();
});

final accountSessionProvider = Provider.family<AccountSession?, String>(
  (ref, id) => ref.watch(accountHubProvider.select((hub) => hub.session(id))),
);

/// Global database (SOCKS / locale / global track). Always available after
/// [main] opens it — does not require an account session.
final globalDatabaseProvider = Provider<GlobalDatabase>(
  (ref) => globalDatabase,
);

final androidNotificationAccessProvider = FutureProvider(
  (ref) => AndroidKeepAlive.notificationAccess(),
);

final spaceSessionsProvider = Provider<List<MatrixSession>>(
  (ref) =>
      ref.watch(activeSessionsProvider).whereType<MatrixSession>().toList(),
);

final hasXmppProvider = Provider<bool>(
  (ref) => ref.watch(
    accountHubProvider.select((hub) => hub.xmppSessions.isNotEmpty),
  ),
);

/// Desktop workspace: 0 = Chats, 1 = Contacts, 2 = Blogs, 3 = Matrix Spaces.
///
/// Shared so [openChat] can switch back to Chats when opening from Contacts
/// on desktop (the side pane only lives on the Chats tab).
final homeTabIndexProvider = StateProvider<int>((ref) => 0);

final uploadAvailableProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, key) async {
    final chat = ChatRef.tryParse(key)!;
    // Presence and unrelated account updates must not restart discovery.
    final (session, online) = ref.watch(
      accountHubProvider.select((hub) {
        final session = hub.session(chat.accountId);
        return (session, session != null && hub.outbox(chat.accountId).online);
      }),
    );
    if (session == null) return false;
    return !online ||
        await session.messaging(chat.conversationId).isUploadAvailable();
  },
);

/// Live message list for one chat ([ChatRef.key]).
final messagesProvider = StreamProvider.autoDispose
    .family<List<ChatMessage>, String>((ref, chatKey) {
      final chat = ChatRef.tryParse(chatKey)!;
      final session = ref.watch(accountSessionProvider(chat.accountId));
      return session?.timeline(chat.conversationId).watch() ??
          Stream.value(const []);
    });

/// Unified multi-account chat list.
///
/// Do **not** `watch(accountHubProvider)` here: every hub [notifyListeners]
/// would recreate this stream, racing stale snapshots (disabled-account rows
/// reappearing) against the live `_sessionChanges` / `_chatsTick` ticks that
/// [AccountHub.watchMergedChats] already listens to.
final chatsProvider = StreamProvider<List<AccountChat>>((ref) {
  return accountHub.watchMergedChats();
});

Stream<List<T>> mergeAccountRows<T>(
  Iterable<Stream<List<T>>> streams,
  int Function(T, T) compare,
) {
  final sources = streams.toList();
  if (sources.isEmpty) return Stream.value([]);
  final latest = <int, List<T>>{};
  final subs = <StreamSubscription<List<T>>>[];
  late StreamController<List<T>> controller;
  controller = StreamController(
    onListen: () {
      for (final (index, stream) in sources.indexed) {
        subs.add(
          stream.listen((rows) {
            latest[index] = rows;
            controller.add(
              latest.values.expand((list) => list).toList()..sort(compare),
            );
          }, onError: controller.addError),
        );
      }
    },
    onCancel: () async {
      await Future.wait(subs.map((sub) => sub.cancel()));
    },
  );
  return controller.stream;
}

final rosterProvider = StreamProvider<List<AccountContact>>((ref) {
  final sessions = ref.watch(activeSessionsProvider);
  return mergeAccountRows<AccountContact>(
    sessions.map((s) => s.contacts.watchContacts()),
    (a, b) =>
        a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
  );
});

final bookmarksProvider = StreamProvider<List<AccountBookmark>>((ref) {
  final sessions = ref.watch(activeSessionsProvider);
  return mergeAccountRows<AccountBookmark>(
    sessions.map((s) => s.contacts.watchBookmarks()),
    (a, b) =>
        a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
  );
});

/// The inbox already owns one live subscription per account. Index its latest
/// snapshot once so a chat doesn't open a second full-list query.
final _conversationsByKey = Provider((ref) {
  final rows = ref.watch(chatsProvider).value ?? const <AccountChat>[];
  return {for (final row in rows) row.ref.key: row};
});
final conversationProvider = Provider.autoDispose.family<Conversation?, String>(
  (ref, key) =>
      ref.watch(_conversationsByKey.select((rows) => rows[key]?.chat)),
);

/// Local metadata, shared by appearance and profile controls.
final chatProvider = FutureProvider.autoDispose.family<Chat?, String>((
  ref,
  key,
) {
  ref.watch(chatRowRevisionProvider);
  final chat = ChatRef.tryParse(key)!;
  final session = ref.watch(accountSessionProvider(chat.accountId));
  if (session == null) return null;
  return accountHub
      .database(chat.accountId)
      .conversationsDao
      .getChat(chat.conversationId);
});

final roomActivityProvider = StreamProvider.autoDispose
    .family<List<RoomActivity>, String>((ref, key) {
      final chat = ChatRef.tryParse(key)!;
      final session = ref.watch(accountSessionProvider(chat.accountId));
      return session?.timeline(chat.conversationId).watchRoomActivity() ??
          Stream.value(const []);
    });

final callHistoryProvider = StreamProvider.autoDispose
    .family<List<CallHistoryEntry>, String>((ref, key) {
      final chat = ChatRef.tryParse(key)!;
      final session = ref.watch(accountSessionProvider(chat.accountId));
      if (session == null) return Stream.value(const []);
      return accountHub
          .database(chat.accountId)
          .callsDao
          .watchCalls(chat.conversationId);
    });

final lastMessageProvider = StreamProvider.autoDispose
    .family<MessagePreview?, String>((ref, chatKey) {
      final chat = ChatRef.tryParse(chatKey)!;
      final session = ref.watch(accountSessionProvider(chat.accountId));
      return session?.timeline(chat.conversationId).watchPreview() ??
          Stream.value(null);
    });

typedef HistoryQuery = ({
  String needle,
  String? key,
  String? account,
  HistoryFilter filter,
});
final historySearchProvider = StreamProvider.autoDispose
    .family<List<MessageMatch>, HistoryQuery>((ref, q) {
      final chat = q.key == null ? null : ChatRef.tryParse(q.key!);
      if (q.key != null && chat == null) {
        return Stream.value([]);
      }
      final id = chat?.accountId ?? q.account;
      final sessions = ref
          .watch(activeSessionsProvider)
          .where((s) => id == null || s.account.id == id);
      return mergeAccountRows<MessageMatch>(
        sessions.map(
          (s) => s.conversations.search(
            q.needle,
            conversationId: chat?.conversationId,
            filter: q.filter,
          ),
        ),
        (a, b) => b.timestamp.compareTo(a.timestamp),
      ).map((rows) => q.filter.allMatches ? rows : rows.take(200).toList());
    });

/// Global unread badge for the Chats destination (muted chats excluded).
final totalUnreadProvider = Provider<int>((ref) {
  try {
    final rows = ref.watch(chatsProvider).value ?? const <AccountChat>[];
    return totalUnreadOf(rows);
  } catch (_) {
    // Bare tests / previews without an installed AccountHub.
    return 0;
  }
});

/// Archived conversations across accounts.
final archivedChatsProvider = StreamProvider<List<AccountChat>>((ref) {
  return accountHub.watchMergedChats(archivedOnly: true);
});

/// One index for conversation pickers and search hits, including archived rooms.
final searchableChatsProvider = Provider.autoDispose((ref) {
  final active = ref.watch(_conversationsByKey);
  final archived = ref.watch(archivedChatsProvider).value;
  if (archived == null || archived.isEmpty) return active;
  // During restore the archive stream can still contain a stale copy.
  return {
    ...active,
    for (final row in archived)
      if (!active.containsKey(row.ref.key)) row.ref.key: row,
  };
});

/// Local originals and incoming translations for a conversation.
final messageTranslationsProvider = StreamProvider.autoDispose
    .family<List<MessageTranslation>, String>((ref, chatKey) {
      final r = localChat(chatKey);
      return r.db.translationsDao.watchMessageTranslations(r.id);
    });

/// Invalidates local metadata after a profile or appearance change.
final chatRowRevisionProvider = StateProvider<int>((ref) => 0);

/// Message IDs in pin order. Keep the stream alive while the sheet is open.
final pinnedIdsProvider = StreamProvider.autoDispose
    .family<List<String>, String>((ref, chatKey) {
      final chat = localChat(chatKey);
      return chat.db.pinsDao.watchPinned(chat.id);
    });

/// Reaction chips for one message in one chat.
///
/// Keyed on chat + stanza id so multi-account DBs do not mix chips, and so
/// "mine" is judged against the owning account's bare JID.
final reactionGroupsProvider = FutureProvider.autoDispose
    .family<List<ReactionGroup>, ({String chatKey, String targetId})>((
      ref,
      args,
    ) async {
      ref.watch(reactionRevisionProvider);
      return messagingFor(args.chatKey).reactions(args.targetId);
    });

/// Bumped whenever a reaction is stored, to invalidate every chip strip.
final reactionRevisionProvider = StateProvider<int>((ref) => 0);
