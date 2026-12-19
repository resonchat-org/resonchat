// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show JID;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/domain/conversation/unread_total.dart';
import 'package:resonchat/domain/messaging/reactions.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/protocols/xmpp/roster/avatar.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/roster/last_seen.dart';
import 'package:resonchat/protocols/xmpp/roster/presence_store.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/translate/chat_auto_translate.dart';
import 'package:resonchat/ui/chat/appearance.dart';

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
final _sessionsProvider = Provider<List<AccountSession>>((ref) {
  ref.watch(accountHubProvider.select((hub) => hub.sessionRevision));
  return ref.read(accountHubProvider).sessions.toList();
});

final _sessionProvider = Provider.family<AccountSession?, String>(
  (ref, id) => ref.watch(accountHubProvider.select((hub) => hub.session(id))),
);

/// Shared prefs DB (SOCKS / locale / global track). Always available after
/// [main] opens it — does not require an account session.
final prefsDatabaseProvider = Provider<PrefsDatabase>((ref) => appPrefs);

/// Selected conversation in column (tablet/desktop) mode, or null.
///
/// Phone layout ignores this and uses stacked `/chat` routes instead.
final selectedChatKeyProvider = StateProvider<String?>((ref) => null);

/// Message to focus when opening a chat in column mode ([openChat]).
///
/// Portrait passes the same value via [OpenChatArgs] on the `/chat` route.
/// Cleared by [ChatPage] after it is applied.
final selectedChatFocusAnchorProvider = StateProvider<String?>((ref) => null);

/// Thread to adopt / lock when opening a chat in column mode ([openChat]).
final selectedChatThreadProvider =
    StateProvider<({String? threadId, bool lock})?>((ref) => null);

/// Home shell tab: 0 = Chats, 1 = Contacts, 2 = Me.
///
/// Shared so [openChat] can switch back to Chats when opening from Contacts
/// in column mode (the side pane only lives on the Chats tab).
final homeTabIndexProvider = StateProvider<int>((ref) => 0);

/// Conversation currently open on screen (phone route or column pane).
///
/// Used by notify policy so a message in the open chat does not buzz.
final openChatKeyProvider = StateProvider<String?>((ref) => null);

/// Database of the first active XMPP account.
final databaseOrNullProvider = Provider<AppDatabase?>((ref) {
  ref.watch(accountHubProvider);
  return accountHub.firstXmppSession?.db;
});

/// Primary [XmppService] when a session is open.
final Provider<XmppService?> xmppServiceOrNullProvider = Provider<XmppService?>(
  (ref) {
    ref.watch(accountHubProvider);
    return accountHub.firstXmppSession?.xmpp;
  },
);

/// Primary account's [XmppService] (settings, “open chat” when one account).
///
/// Throws when no session is open — use [xmppServiceOrNullProvider] for UI that
/// must not crash after every account is disabled.
final Provider<XmppService> xmppServiceProvider = Provider<XmppService>((ref) {
  final xmpp = ref.watch(xmppServiceOrNullProvider);
  if (xmpp == null) {
    throw StateError('xmppServiceProvider: no account session');
  }
  return xmpp;
});

final uploadAvailableProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, key) async {
    ref.watch(accountHubProvider);
    return messagingFor(key).isUploadAvailable();
  },
);

/// Live message list for one chat ([ChatRef.key]).
final messagesProvider = StreamProvider.autoDispose
    .family<List<ChatMessage>, String>((ref, chatKey) {
      final chat = ChatRef.tryParse(chatKey)!;
      final session = ref.watch(_sessionProvider(chat.accountId));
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

Stream<List<T>> _mergedRows<T>(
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
  final sessions = ref.watch(_sessionsProvider);
  return _mergedRows<AccountContact>(
    sessions.map((s) => s.contacts.watchContacts()),
    (a, b) =>
        a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
  );
});

final bookmarksProvider = StreamProvider<List<AccountBookmark>>((ref) {
  final sessions = ref.watch(_sessionsProvider);
  return _mergedRows<AccountBookmark>(
    sessions.map((s) => s.contacts.watchBookmarks()),
    (a, b) =>
        a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
  );
});

/// The inbox already owns one live subscription per account. Index its latest
/// snapshot once so a chat doesn't open a second full-list query.
final _conversationsByKey = Provider((ref) {
  final rows = ref.watch(chatsProvider).value ?? const <AccountChat>[];
  return {for (final row in rows) row.ref.key: row.chat};
});
final conversationProvider = Provider.autoDispose.family<Conversation?, String>(
  (ref, key) => ref.watch(_conversationsByKey.select((rows) => rows[key])),
);

/// Local metadata, shared by appearance and profile controls.
final chatProvider = FutureProvider.autoDispose.family<Chat?, String>((
  ref,
  key,
) {
  ref.watch(chatRowRevisionProvider);
  final chat = ChatRef.tryParse(key)!;
  final session = ref.watch(_sessionProvider(chat.accountId));
  if (session == null) return null;
  return accountHub.database(chat.accountId).getChat(chat.conversationId);
});

final lastMessageProvider = StreamProvider.autoDispose.family<String?, String>((
  ref,
  chatKey,
) {
  final chat = ChatRef.tryParse(chatKey)!;
  final session = ref.watch(_sessionProvider(chat.accountId));
  return session?.timeline(chat.conversationId).watchPreview() ??
      Stream.value(null);
});

/// Live capability snapshot for a chat, or null while resolving.
///
/// The encryption info page shows this so the user can see exactly which
/// devices are counted as recipients.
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

  /// One-line description for the user.
  ///
  /// RFC 6121: `to` means *we* are subscribed to *their* presence — we see
  /// them. `from` means *they* are subscribed to ours — they see us. Stating
  /// these the other way round sends the user to fix the wrong side.
  String get summary => switch (subscription) {
    'both' => 'mutual',
    'to' =>
      asked
          ? 'you can see them; your request is pending'
          : 'you can see them; they cannot see you',
    'from' =>
      asked
          ? 'they can see you; your request is pending'
          : 'they can see you; you cannot see them',
    _ => 'not a contact',
  };
}

final chatCapabilitiesProvider =
    FutureProvider.family<ChatCapabilities?, String>((ref, chatKey) async {
      ref.watch(accountHubProvider);
      final r = resolveChatKey(chatKey);
      final xmpp = r.session.xmpp;
      // B-track capability must not wait on the classic OMEMO manager.
      if (xmpp.omemo == null && !(xmpp.bTrackReady)) return null;
      final caps = await xmpp.capabilitiesFor(JID.fromString(r.jid));
      if (caps == null || !caps.reliable) return null;
      return caps;
    });

/// Outbound [Track] for a chat, or [Track.standard] while resolving.
///
/// The track messages in [chatJid] go out on: the per-conversation override
/// if the user set one, otherwise the global default.
///
/// This is the *choice*, not a negotiated answer and not what the peer
/// supports. Keeping the three apart is the whole point — a value that blended
/// them would silently change what the user asked for whenever a capability
/// lookup came back different.
///
/// The default is [Track.standard]: it is the only track a third-party client
/// can read, and a fresh install that starts on plaintext would hand every new
/// conversation to anyone with access to the server.
final chatTrackProvider = FutureProvider.family<Track, String>((
  ref,
  chatKey,
) async {
  final global = ref.watch(globalTrackProvider.future);
  final r = resolveChatKey(chatKey);
  final override = await r.session.db.trackOverride(r.jid);
  return override ?? await global;
});

/// Full-text search across every conversation, newest first.
///
final messageSearchProvider = StreamProvider.autoDispose
    .family<List<MessageMatch>, String>((ref, needle) {
      if (needle.trim().isEmpty) return Stream.value(const []);
      final sessions = ref.watch(_sessionsProvider);
      return _mergedRows<MessageMatch>(
        sessions.map((s) => s.conversations.search(needle)),
        (a, b) {
          final byTime = b.timestamp.compareTo(a.timestamp);
          return byTime != 0 ? byTime : b.ref.key.compareTo(a.ref.key);
        },
      ).map((rows) => rows.length > 200 ? rows.sublist(0, 200) : rows);
    });

/// Search inside one conversation.
final chatMessageSearchProvider = StreamProvider.autoDispose
    .family<List<MessageMatch>, ({String chatJid, String needle})>((ref, args) {
      if (args.needle.trim().isEmpty) return Stream.value(const []);
      final chat = ChatRef.tryParse(args.chatJid);
      if (chat == null) return Stream.value(const []);
      return ref
              .watch(_sessionProvider(chat.accountId))
              ?.conversations
              .search(args.needle, conversationId: chat.conversationId) ??
          Stream.value(const []);
    });

/// One contact's avatar, fetched once and re-fetched only when its hash moves.
///
/// An [avatarRevision] is passed as `ref.watch`'s argument so an avatar push
/// invalidates every avatar at once without the caller having to know which
/// contacts changed.
final contactAvatarProvider = FutureProvider.family<Uint8List?, String>((
  ref,
  jid,
) async {
  if (jid.startsWith('!') || jid.startsWith('@')) return null;
  ref.watch(avatarRevisionProvider);
  // No live session (all accounts disabled): keep seeded cache / initials.
  final xmpp = ref.watch(xmppServiceOrNullProvider);
  final db = ref.watch(databaseOrNullProvider);
  final parsed = JID.fromString(jid);
  final bare = parsed.toBare();
  // Gajim GroupchatParticipant: full room/nick is the occupant address.
  // A public room hides real JIDs, so this is the path those members take.
  final isOccupantAddress = parsed.resource.isNotEmpty;
  if (isOccupantAddress) {
    // Presence often arrives after the first paint. Without this, the
    // provider keeps the "no hash yet" result until something else bumps
    // [avatarRevisionProvider].
    for (final session in accountHub.xmppSessions) {
      final sub = session.xmpp.vcardAvatarUpdates.listen((updated) {
        if (updated == parsed.toString()) ref.invalidateSelf();
      });
      ref.onDispose(sub.cancel);
    }
    return _loadOccupantAvatar(parsed, jid);
  }

  final seeded = _avatarBlobCache[jid];
  if (xmpp == null) {
    return (seeded != null && seeded.isNotEmpty) ? seeded : null;
  }
  final manager = xmpp.avatarManager;

  // XEP-0084 (own / contact PEP) — bare JIDs only; occupants use vCard.
  if (manager != null && db != null) {
    final id = await latestAvatarId(manager, bare);
    if (id != null) {
      // Same item id as last time means the bytes are the same, and the fetch
      // is the expensive part.
      if (await lastAvatarHash(db, jid) == id) {
        return _avatarBlobCache[jid];
      }
      final avatar = await fetchAvatar(manager, bare, id: id);
      if (avatar != null) {
        await noteAvatarChanged(db, jid, id);
        _avatarBlobCache[jid] = avatar.bytes;
        return avatar.bytes;
      }
    }
  }

  // Local publish this session (own avatar or MUC vCard) — keep showing it
  // even when PEP metadata is empty (rooms never publish XEP-0084).
  if (seeded != null && seeded.isNotEmpty) return seeded;

  // Room vCard-temp PHOTO. Occupants return above: their IQ goes to
  // room/nick and is accepted only when it matches the presence hash.
  final vcard = xmpp.vcard;
  if (vcard == null) return null;
  final fromVcard = await fetchVCardAvatar(vcard, bare);
  if (fromVcard == null) return null;
  _avatarBlobCache[jid] = fromVcard.bytes;
  if (db != null) {
    final hash = await fromVcard.hash;
    await noteAvatarChanged(db, jid, hash);
  }
  return fromVcard.bytes;
});

/// Bumped when any contact republishes their avatar.
final avatarRevisionProvider = StateProvider<int>((ref) => 0);

/// Bytes already fetched this session, so a re-render never re-fetches.
final _avatarBlobCache = <String, Uint8List>{};

/// Seed the in-memory avatar cache after a local publish (own / MUC).
void seedAvatarCache(String jid, Uint8List bytes) {
  _avatarBlobCache[jid] = bytes;
}

/// Occupant face for [cacheKey] (`room@server/nick`).
///
/// XEP-0153, the way Gajim loads a GroupchatParticipant: presence on that
/// full JID carries `<x xmlns='vcard-temp:x:update'><photo>sha1</photo></x>`.
/// No hash, or an empty `<photo/>`, means there is nothing to fetch — a
/// query without one is answered by the room, and the room's PHOTO is what
/// then shows up on every anonymous member. A photo is kept only when its
/// SHA-1 equals the hash that presence advertised.
Future<Uint8List?> _loadOccupantAvatar(JID occupant, String cacheKey) async {
  XmppSession? owner;
  String? advertised;
  for (final session in accountHub.xmppSessions) {
    final hash = session.xmpp.vcard?.photoHashFor(occupant);
    if (hash == null) continue;
    owner = session;
    advertised = hash;
    break;
  }
  final seeded = _avatarBlobCache[cacheKey];
  if (advertised == null || advertised.isEmpty) {
    // Drop a room photo cached under this nick by an earlier bare-JID query.
    if (seeded != null) _avatarBlobCache.remove(cacheKey);
    return null;
  }
  if (seeded != null && seeded.isNotEmpty) {
    final seededHash = await AvatarData(
      bytes: seeded,
      mimeType: 'image/png',
    ).hash;
    if (occupantAvatarAccepted(
      advertisedSha1: advertised,
      photoSha1: seededHash,
    )) {
      return seeded;
    }
    _avatarBlobCache.remove(cacheKey);
  }
  final vcard = owner!.xmpp.vcard;
  if (vcard == null) return null;
  final avatar = await fetchVCardAvatar(vcard, occupant);
  if (avatar == null) return null;
  final got = await avatar.hash;
  // Presence can move the hash while the IQ is in flight. The bytes have to
  // match what is advertised now, not what was advertised when we asked.
  final current = owner.xmpp.vcard?.photoHashFor(occupant);
  if (!occupantAvatarAccepted(advertisedSha1: current, photoSha1: got)) {
    return null;
  }
  _avatarBlobCache[cacheKey] = avatar.bytes;
  await noteAvatarChanged(owner.db, cacheKey, got);
  return avatar.bytes;
}

/// The room we are currently in, or null.
///
/// Keyed by [ChatRef.key] so multi-account sessions use
/// the owning [XmppService], not only the primary account.
final roomStateProvider = FutureProvider.family<GroupChat?, String>((
  ref,
  chatKey,
) async {
  // Re-reads when the occupant stream fires, so a new arrival shows up without
  // anything having to invalidate this.
  ref.watch(roomOccupantsProvider(chatKey));
  final r = resolveChatKey(chatKey);
  // Single local-first entry: members UI and read rings share this path.
  return r.session.xmpp.roomChatForDisplay(r.jid);
});

/// Occupants of the room for [chatKey], updated as presence arrives.
final roomOccupantsProvider = StreamProvider.family<List<Occupant>, String>((
  ref,
  chatKey,
) {
  final r = resolveChatKey(chatKey);
  return r.session.xmpp
      .roomOccupants(r.jid)
      .map((chat) => chat?.occupants ?? const []);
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
  final session = ref.watch(_sessionProvider(chat.accountId));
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

/// Aggregated RFC 6121 presence for a 1:1 chat (null = offline / unknown).
/// Global pref: pinned status banner at the top of 1:1 chats.
final pinnedStatusEnabledProvider = FutureProvider<bool>((ref) async {
  try {
    return await appPrefs.pinnedStatusMessageEnabled();
  } catch (_) {
    return true;
  }
});

final contactPresenceProvider = StreamProvider.family<ContactPresence?, String>(
  (ref, chatKey) async* {
    final chat = ChatRef.tryParse(chatKey)!;
    final session = ref.watch(_sessionProvider(chat.accountId));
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

/// Archived conversations across accounts.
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

final archivedChatsProvider = StreamProvider<List<AccountChat>>((ref) {
  return accountHub.watchMergedChats(archivedOnly: true);
});

/// How [chatJid] looks: wallpaper, bubble shape, accent.
final chatAppearanceProvider = FutureProvider.autoDispose
    .family<ChatAppearance, String>((ref, chatKey) async {
      final chat = await ref.watch(chatProvider(chatKey).future);
      return chat == null
          ? const ChatAppearance()
          : ChatAppearance.decode(chat.appearance);
    });

/// Stores [raw] as the display name for [chatKey].
///
/// Blank clears it. A name [LocalNickname] refuses is not written, and the
/// caller is told so it can explain why. A roster sync does not touch this
/// column: the display name outranks the roster name and the room name.
Future<bool> setConversationDisplayName(
  WidgetRef ref,
  String chatKey,
  String raw,
) async {
  final nick = LocalNickname.tryParse(raw);
  if (nick == null && raw.trim().isNotEmpty) return false;
  final r = localChat(chatKey);
  await r.db.setLocalNickname(r.id, nick);
  ref.read(chatRowRevisionProvider.notifier).state =
      ref.read(chatRowRevisionProvider) + 1;
  return true;
}

/// Stores [appearance] for [chatKey], or clears it when null.
Future<void> setChatAppearance(
  WidgetRef ref,
  String chatKey,
  ChatAppearance? appearance,
) async {
  final r = localChat(chatKey);
  await r.db.setChatAppearance(r.id, appearance?.encode());
  ref.read(chatRowRevisionProvider.notifier).state =
      ref.read(chatRowRevisionProvider) + 1;
}

/// Auto-translate target language for one conversation.
final chatAutoTranslateProvider =
    FutureProvider.family<ChatAutoTranslate, String>((ref, chatKey) async {
      ref.watch(chatRowRevisionProvider);
      final r = localChat(chatKey);
      final stored = await r.db.chatAutoTranslate(r.id);
      return ChatAutoTranslate(lang: stored);
    });

/// Stores [setting] for [chatKey]. [ChatAutoTranslate.off] clears it.
Future<void> setChatAutoTranslateSetting(
  WidgetRef ref,
  String chatKey,
  ChatAutoTranslate setting,
) async {
  final r = localChat(chatKey);
  await r.db.setChatAutoTranslate(chatJid: r.id, lang: setting.lang);
  ref.read(chatRowRevisionProvider.notifier).state =
      ref.read(chatRowRevisionProvider) + 1;
}

/// XEP-0171 translations stored for messages in one conversation.
final messageTranslationsProvider = StreamProvider.autoDispose
    .family<List<MessageTranslation>, String>((ref, chatKey) {
      final r = localChat(chatKey);
      return r.db.watchMessageTranslations(r.id);
    });

/// Invalidates local metadata after a profile or appearance change.
final chatRowRevisionProvider = StateProvider<int>((ref) => 0);

final subscriptionRequestsProvider = StreamProvider<List<ContactRequest>>((
  ref,
) {
  final sessions = ref.watch(_sessionsProvider);
  return _mergedRows<ContactRequest>(
    sessions.map((s) => s.contacts.watchRequests()),
    (a, b) => b.askedAt.compareTo(a.askedAt),
  );
});

final roomInvitationsProvider = StreamProvider<List<GroupInvitation>>((ref) {
  final sessions = ref.watch(_sessionsProvider);
  return _mergedRows<GroupInvitation>(
    sessions.map((s) => s.contacts.watchInvitations()),
    (a, b) => b.invitedAt.compareTo(a.invitedAt),
  );
});

/// Incoming subscription requests plus room invitations.
///
/// Outgoing requests are waiting on the other person, so they do not count.
final actionablePendingCountProvider = Provider<int>((ref) {
  final requests =
      ref.watch(subscriptionRequestsProvider).asData?.value ?? const [];
  final invites = ref.watch(roomInvitationsProvider).asData?.value ?? const [];
  var incoming = 0;
  for (final row in requests) {
    if (!row.outgoing) incoming++;
  }
  return incoming + invites.length;
});

/// Live MUC subject text previously marked read (dismissed) for [chatKey].
final mucSubjectReadProvider = FutureProvider.family<String?, String>((
  ref,
  chatKey,
) {
  ref.watch(mucSubjectReadRevisionProvider);
  final r = resolveChatKey(chatKey);
  return r.session.db.mucSubjectRead(r.jid);
});

final mucSubjectReadRevisionProvider = StateProvider<int>((ref) => 0);

/// Marks [subject] as read so the floating topic banner stays hidden until it
/// changes.
Future<void> markMucSubjectRead(
  WidgetRef ref,
  String chatKey,
  String subject,
) async {
  final r = resolveChatKey(chatKey);
  await r.session.db.setMucSubjectRead(r.jid, subject);
  ref.read(mucSubjectReadRevisionProvider.notifier).state =
      ref.read(mucSubjectReadRevisionProvider) + 1;
}

/// Stanza ids pinned in [chatKey], most recent first.
final pinnedIdsProvider = StreamProvider.autoDispose
    .family<List<String>, String>((ref, chatKey) {
      final r = localChat(chatKey);
      return r.db.watchPinned(r.id);
    });

/// Pins or unpins a message.
Future<void> togglePinned(
  WidgetRef ref,
  String chatKey,
  String stanzaId,
) async {
  final r = localChat(chatKey);
  await r.db.togglePinned(r.id, stanzaId);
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

/// The override set for [chatJid], or null when there is none.
///
/// Separate from [chatTrackProvider] because "inherits the global default" and
/// "is set to the same value as the global default" are different states: only
/// the first one follows a later change to the default.
final chatTrackOverrideProvider = FutureProvider.family<Track?, String>((
  ref,
  chatKey,
) {
  final r = resolveChatKey(chatKey);
  return r.session.db.trackOverride(r.jid);
});

/// The track used by conversations with no override of their own.
final globalTrackProvider = FutureProvider<Track>(
  (ref) => ref.watch(prefsDatabaseProvider).globalTrack(),
);

/// Pins [chatKey] to [track], or clears the override when null.
Future<void> setChatTrack(WidgetRef ref, String chatKey, Track? track) async {
  final r = resolveChatKey(chatKey);
  await r.session.db.setTrackOverride(r.jid, track);
  ref.invalidate(chatTrackOverrideProvider(chatKey));
  ref.invalidate(chatTrackProvider(chatKey));
}

/// What the user selected for future sends. Received bubbles use the
/// per-message protection supplied by the timeline instead.
final conversationEncryptionProvider =
    Provider.family<EncryptionScheme?, (String, bool)>((ref, input) {
      final (key, canEncrypt) = input;
      final session = ref.watch(
        _sessionProvider(ChatRef.tryParse(key)!.accountId),
      );
      if (session == null) return null;
      if (session.account.protocol == ProtocolId.matrix) {
        final encrypted =
            ref.watch(conversationProvider(key))?.canEncrypt ?? canEncrypt;
        return encrypted ? EncryptionScheme.megolm : EncryptionScheme.plaintext;
      }
      final track = canEncrypt
          ? ref.watch(chatTrackProvider(key)).value ?? Track.standard
          : Track.none;
      return track.scheme;
    });

final contactStatusProvider =
    Provider.family<String, (String, AppLocalizations)>((ref, args) {
      final (key, l10n) = args;
      final presence = ref.watch(contactPresenceProvider(key)).value;
      final label = presenceLabel(l10n, presence?.show);
      final seen = lastSeenLine(l10n, presence?.idleSince);
      return seen == null ? label : '$label ($seen)';
    });
