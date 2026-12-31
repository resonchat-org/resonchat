// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// [Chats.lastActivity] when a conversation has no messages.
///
/// Sorts empty chats to the bottom of the list. Must not be "now" — roster
/// sync and cold start used to stamp login time onto every contact.
final DateTime chatActivityEpoch = DateTime.fromMillisecondsSinceEpoch(0);

/// One conversation: a 1:1 contact or a MUC room (Conversations MODE_MULTI).
///
/// Rooms are **not** roster contacts. [isGroup] + [mucNick] are what distinguish
/// them: subscription/PEP/1:1 OMEMO capability checks must not run against a
/// room bare JID.
class Chats extends Table {
  TextColumn get jid => text()();
  TextColumn get title => text().withDefault(const Constant(''))();
  DateTimeColumn get lastActivity =>
      dateTime().withDefault(currentDateAndTime)();

  /// Serialised [ChatAppearance] for this conversation, or empty for the
  /// default.
  ///
  /// Per conversation rather than global, because that is the setting people
  /// actually use: one person whose bubbles you want to tell apart at a glance.
  /// A single global setting would be a settings screen with nothing in it.
  TextColumn get appearance => text().withDefault(const Constant(''))();

  /// Pinned to the top of the chat list.
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();

  /// Conversations "notify never": no shade entry, even for highlights.
  ///
  /// Combined with [alwaysNotify] for groups (see [ChatNotifyMode]). A local
  /// decision — there is no standard way to tell a server to suppress pushes
  /// for one conversation.
  BoolColumn get muted => boolean().withDefault(const Constant(false))();

  /// Conversations `alwaysNotify`. When false (and not [muted]), only nick
  /// highlights / MUC PMs alert. Ignored for 1:1 (use [muted] alone).
  BoolColumn get alwaysNotify => boolean().withDefault(const Constant(true))();

  /// JSON list of bare JIDs or `nick:` keys who still notify while this
  /// group is silenced. Empty for 1:1 and when nobody is excepted.
  TextColumn get notifyExcept => text().withDefault(const Constant('[]'))();

  /// Moved out of the main list into the archive.
  BoolColumn get archived => boolean().withDefault(const Constant(false))();

  /// Unread inbound messages.
  ///
  /// Counted rather than derived, because "unread" has to survive the app
  /// being closed: deriving it from the message table means every launch
  /// re-reads the whole transcript to work out what was already read.
  IntColumn get unreadCount => integer().withDefault(const Constant(0))();

  /// Unread messages that highlighted us (nick / MUC PM).
  ///
  /// Separate from [unreadCount] the way Telegram keeps
  /// `unread_mentions_count`: the chat list can show an `@` badge beside
  /// the ordinary unread pill.
  IntColumn get unreadMentions => integer().withDefault(const Constant(0))();

  /// Where the reader had got to, so a jump lands in the right place.
  DateTimeColumn get lastReadAt => dateTime().withDefault(currentDateAndTime)();

  /// Tie break for XMPP's second-precision timestamp. Null until an explicit
  /// boundary has been recorded (including databases predating this column).
  IntColumn get lastReadId => integer().nullable()();

  /// The track the user picked for this conversation, or empty for "use the
  /// global default".
  ///
  /// Deliberately not a foreign key to a settings table: the choice is about
  /// this conversation, and the default is a fallback the row simply does not
  /// override. Null also means "never chosen", which is what keeps a fresh
  /// install on the standard track instead of silently inheriting whatever a
  /// previous conversation was set to.
  TextColumn get trackOverride => text().withDefault(const Constant(''))();

  /// True for XEP-0045 rooms (Conversations `MODE_MULTI`).
  ///
  /// Stored rather than inferred from the JID: a bare `room@conference`
  /// and a contact share the same address shape, and guessing from
  /// `conference.` in the domain is how rooms get treated as contacts.
  BoolColumn get isGroup => boolean().withDefault(const Constant(false))();

  /// Our nickname in this room when [isGroup], empty for 1:1.
  ///
  /// Property of the join (Conversations bookmark nick / MucOptions), not of
  /// the room address. Empty means we have not joined yet / left without a
  /// nick to rejoin with.
  TextColumn get mucNick => text().withDefault(const Constant(''))();

  /// Conversations `isPrivateAndNonAnonymous` — only these rooms may use OMEMO.
  ///
  /// From disco `muc_membersonly` + `muc_nonanonymous`. Public / anonymous
  /// rooms stay plaintext groupchat.
  BoolColumn get mucPrivateNonAnonymous =>
      boolean().withDefault(const Constant(false))();

  /// Display name (Gajim): the name this user gives the conversation.
  ///
  /// Stored as [LocalNickname.encode], or empty when unset. Not the roster
  /// name, the bookmark name, the room's own name, or the nick we join a
  /// room with — those live in [title] and [mucNick] and are rewritten when
  /// roster, bookmarks, or disco sync. Nothing here is sent.
  TextColumn get localNickname => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {jid};
}

/// The name lists, the conversation title, and notifications draw.
extension ConversationNaming on Chat {
  String get conversationName => conversationDisplayName(
    storedLocalNickname: localNickname,
    title: title,
    jid: jid,
    isRoom: isGroup,
  );
}

extension ReadBoundary on Chat {
  bool covers(DateTime timestamp, int id) {
    final seconds = timestamp.millisecondsSinceEpoch ~/ 1000;
    final read = lastReadAt.millisecondsSinceEpoch ~/ 1000;
    return seconds < read || (seconds == read && id <= (lastReadId ?? 0));
  }
}
