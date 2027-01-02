// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

part of '../account_database.dart';

/// One stored message. Both the ciphertext context (`encMode`) and —
/// unless the user opts out (Q5) — the plaintext are kept so history
/// survives restarts (M1 acceptance).
class Messages extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get chatJid => text().references(Chats, #jid)();
  TextColumn get sender => text()();

  /// Stanza id, used to match XEP-0184 delivery receipts.
  ///
  /// For messages we sent this is the origin-id, which is also the message
  /// `id`. Reactions and edits address that. A group retraction addresses
  /// [roomStanzaId] instead.
  TextColumn get stanzaId => text().withDefault(const Constant(''))();

  /// Stanza-id the room assigned (XEP-0359), empty outside a group chat.
  ///
  /// XEP-0424 retracts a group message by this id, not by the sender's
  /// origin-id.
  TextColumn get roomStanzaId => text().withDefault(const Constant(''))();

  /// Empty for direct chats and unclassified legacy rows. A room message is
  /// either explicitly public or bound to a private occupant at insertion.
  TextColumn get mucRoute => text().withDefault(const Constant(''))();
  TextColumn get body => text()();
  DateTimeColumn get timestamp => dateTime().withDefault(currentDateAndTime)();
  TextColumn get encMode => text().withDefault(const Constant('NO'))();
  BoolColumn get incoming => boolean()();

  /// A history pull is not a fresh delivery. A later live or catch-up copy
  /// can promote this row exactly once, without creating another bubble.
  BoolColumn get silentHistory =>
      boolean().withDefault(const Constant(false))();

  /// Bare real JIDs that sent `<displayed/>` for this message, JSON array.
  ///
  /// Used in private non-anonymous rooms (Conversations `ReadByMarker`).
  /// Empty for 1:1, where [sendStatus] records delivery and read markers.
  TextColumn get readBy => text().withDefault(const Constant('[]'))();

  /// Conversations `Message.status` ([MessageSendStatus]).
  ///
  /// Outgoing rows start as [MessageSendStatus.waiting] / `.unsend` when the
  /// user hits send — including when the socket is down — and only move to
  /// `.sendReceived` once a receipt or MUC reflection confirms them.
  IntColumn get sendStatus => integer().withDefault(const Constant(0))();

  /// True when the sender attached `<markable/>` (XEP-0333).
  ///
  /// Conversations only sends a displayed marker for markable messages.
  BoolColumn get markable => boolean().withDefault(const Constant(false))();

  /// Set when this message came from another of our own devices
  /// (XEP-0280 carbon), so the UI can avoid a duplicate bubble.
  BoolColumn get isCarbon => boolean().withDefault(const Constant(false))();

  /// Why the server refused this message, empty when nothing went wrong.
  ///
  /// A message that comes back as `<message type='error'/>` was never
  /// delivered. Showing it as an ordinary outgoing bubble is a lie: the
  /// usual causes are a server service policy, a non-mutual subscription, or
  /// a blocked account, and each needs a different thing from the user.
  TextColumn get deliveryError => text().withDefault(const Constant(''))();

  /// True once the sender retracted this message for everyone (XEP-0424).
  ///
  /// The body is kept rather than cleared. Clearing it would look identical to
  /// the message having been encrypted and unreadable, and the two need
  /// different words — and it would make "show the message anyway" impossible
  /// for the person who sent it.
  BoolColumn get retracted => boolean().withDefault(const Constant(false))();

  /// When the retraction arrived.
  ///
  /// Nullable with no default, deliberately: a SQL default would fill this on
  /// every row, so `retractedAt != null` would be true of every message and the
  /// column could not answer the only question anyone asks of it. This is the
  /// same reasoning as [editedAt] below.
  DateTimeColumn get retractedAt => dateTime().nullable()();

  /// Who retracted it, when that person is not the sender.
  ///
  /// Empty for a self-retraction (XEP-0424). A moderator's room nick
  /// (XEP-0425) when someone else retracted the message.
  TextColumn get retractedBy => text().withDefault(const Constant(''))();

  /// Why a moderator retracted it (XEP-0425).
  ///
  /// Empty when they gave no reason, and empty for a self-retraction. The
  /// transcript omits the reason clause in that case.
  TextColumn get retractedReason => text().withDefault(const Constant(''))();

  /// Origin-id of the message this one replies to (XEP-0461), or empty.
  TextColumn get replyTo => text().withDefault(const Constant(''))();

  /// The quoted text, copied into this row.
  ///
  /// Denormalised on purpose. A quote is only useful if it still reads
  /// correctly after the quoted message is deleted, retracted, or simply never
  /// loaded — and the quoted message is the thing most likely to disappear,
  /// since retracting it is a normal thing to do. Re-reading it from the target
  /// row means a reply turns into an empty quote the moment its target goes.
  TextColumn get replyBody => text().withDefault(const Constant(''))();

  /// Nickname of the quoted message's author, for the same reason.
  TextColumn get replyAuthor => text().withDefault(const Constant(''))();

  /// RFC 6121 `<thread/>` id (message threads / monocles 消息串), or empty.
  TextColumn get threadId => text().withDefault(const Constant(''))();

  /// Optional `parent` on `<thread/>` when forking a sub-thread.
  TextColumn get threadParent => text().withDefault(const Constant(''))();

  /// Origin chat/room bare JID for a XEP-0297 user forward (empty if none).
  ///
  /// Tapping the forward card opens or joins this conversation.
  TextColumn get forwardFromJid => text().withDefault(const Constant(''))();

  /// Display label for the original author of a forwarded message.
  TextColumn get forwardAuthor => text().withDefault(const Constant(''))();

  /// Inner plaintext body of a XEP-0297 user forward.
  TextColumn get forwardBody => text().withDefault(const Constant(''))();

  /// MUC room stanza-id of the original (empty for 1:1 — no cross-client jump).
  TextColumn get forwardOriginId => text().withDefault(const Constant(''))();

  /// When the forwarder received the original (XEP-0203 on `<forwarded/>`).
  DateTimeColumn get forwardStamp => dateTime().nullable()();

  /// Set once this message was corrected (XEP-0308).
  DateTimeColumn get editedAt => dateTime().nullable()();

  /// HTTP File Upload / OOB share URL (`https://…` or `aesgcm://…#iv+key`).
  ///
  /// Empty when the message is plain text. The body usually repeats this URL
  /// (Conversations), so the column exists so the UI can treat file messages
  /// without re-parsing every body.
  TextColumn get mediaUrl => text().withDefault(const Constant(''))();

  /// Declared MIME type when known (upload Content-Type / sniff), else empty.
  TextColumn get mediaMime => text().withDefault(const Constant(''))();

  /// Original file name when known, else empty.
  TextColumn get mediaName => text().withDefault(const Constant(''))();

  /// True when this inbound group message highlighted us (nick match or MUC PM).
  ///
  /// Stored at insert time (Conversations detects at paint; Telegram stores
  /// `mentioned` on the message). Persistence means the bubble still marks
  /// the mention after a nick change, and the chat-list `@` badge can count
  /// without re-parsing every body.
  BoolColumn get mentionsMe => boolean().withDefault(const Constant(false))();
}

/// One message the user pinned inside a conversation.
///
/// Pinned client-side: there is no standard way to tell a server "this message
/// is the important one in this chat", and inventing one that only this app
/// understands would make the feature invisible to every other client on the
/// conversation.
class PinnedMessages extends Table {
  TextColumn get chatJid => text()();
  TextColumn get stanzaId => text()();

  /// Highest first in the UI, so the most recently pinned is the one found.
  DateTimeColumn get pinnedAt => dateTime().withDefault(currentDateAndTime)();

  /// Tiebreaker for [pinnedAt], descending.
  ///
  /// Not decoration: drift stores a DateTime at second precision, so two pins
  /// made within the same second have an identical timestamp and the order
  /// between them is whatever the query planner happens to produce. A user who
  /// pins two messages quickly would find the list reordering itself between
  /// opens.
  IntColumn get sequence => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {chatJid, stanzaId};
}

/// A correction whose message has not arrived yet (XEP-0308).
///
/// Order is not ours to choose: a correction can legitimately arrive before
/// the message it corrects — over a slow link, out of two resource
/// connections, or because the original was archived and never loaded. Storing
/// the correction as a message of its own shows the same text twice, once
/// stale and once correct, which is worse than showing nothing for a moment.
///
/// Held by conversation and target id and consumed when the message lands.
class PendingCorrections extends Table {
  TextColumn get chatJid => text()();
  TextColumn get targetId => text()();

  TextColumn get body => text()();
  TextColumn get encMode => text().withDefault(const Constant('NO'))();
  DateTimeColumn get correctedAt =>
      dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {chatJid, targetId};
}

/// One emoji reaction by one person on one message (XEP-0444).
///
/// Reactions are per-reactor, not per-message: two people reacting with the
/// same emoji is one row each, and the count is the number of rows. Collapsing
/// them into a message-level count would make "who reacted" unrecoverable,
/// which is the only thing that lets someone take their own back.
///
/// [targetId] is the *origin-id* of the message being reacted to (XEP-0359),
/// never the server's stanza id: the two differ once the message has been
/// archived and replayed, and a reaction keyed on the server id stops matching
/// after a MAM import.
class Reactions extends Table {
  TextColumn get chatJid => text()();
  TextColumn get targetId => text()();

  /// The emoji. Not an icon or a code point: reactions cross clients, so the
  /// value has to be something both ends render the same way.
  TextColumn get emoji => text()();

  /// Bare JID of the reactor.
  TextColumn get reactor => text()();

  /// Time of the latest complete set, including withdrawals.
  DateTimeColumn get reactedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {chatJid, targetId, emoji, reactor};
}

const publicRoomRoute = 'groupchat';

extension PublicMessageRoute on Message {
  bool get publicRoomMessage =>
      mucRoute == publicRoomRoute ||
      (mucRoute.isEmpty && roomStanzaId.isNotEmpty);
}

/// Each database belongs to one account. The event key is the XMPP local
/// row id or the Matrix event id, never an untrusted XMPP stanza id.
@TableIndex(name: 'download_path', columns: {#path})
class MessageDownloads extends Table {
  TextColumn get chat => text()();
  TextColumn get event => text()();
  TextColumn get path => text()();

  IntColumn get size => integer().nullable()();
  // Zero means an authenticated scan found no supported duration.
  IntColumn get durationMs => integer().nullable()();
  IntColumn get width => integer().nullable()();
  IntColumn get height => integer().nullable()();

  @override
  Set<Column> get primaryKey => {chat, event};
}
