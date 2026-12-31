// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Local persistence. Schema + queries are shared; the executor is swapped:
//   native → SQLCipher / SQLite file (`database_connection_io.dart`)
//   web    → SQLite3MultipleCiphers Wasm over OPFS / IndexedDB (`database_connection_web.dart`)

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/domain/messaging/message_preview.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/room_activity.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_link.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/database_connection.dart';
import 'package:resonchat/protocols/xmpp/chat/group_read.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans.dart'
    show prefPeertransAdminsOnlyKey;
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';

part 'database.g.dart';

typedef MessageDeletion = ({int count, List<String> paths});

const publicRoomRoute = 'groupchat';

extension PublicMessageRoute on Message {
  bool get publicRoomMessage =>
      mucRoute == publicRoomRoute ||
      (mucRoute.isEmpty && roomStanzaId.isNotEmpty);
}

/// [Chats.lastActivity] when a conversation has no messages.
///
/// Sorts empty chats to the bottom of the list. Must not be "now" — roster
/// sync and cold start used to stamp login time onto every contact.
final DateTime chatActivityEpoch = DateTime.fromMillisecondsSinceEpoch(0);

/// One RFC 6121 thread summary for profile "recent threads" lists.
class RecentMessageThread {
  const RecentMessageThread({
    required this.threadId,
    required this.threadParent,
    required this.preview,
    required this.lastTime,
  });

  final String threadId;
  final String threadParent;
  final String preview;
  final DateTime lastTime;
}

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

/// Per-conversation auto-translate target. One language; a missing row is off.
///
/// The send replaces the body with a translation into [lang]. The typed
/// original is stored separately and is not put on the stanza.
class ChatTranslateSettings extends Table {
  TextColumn get chatJid => text()();

  /// ISO 639 primary tag (`en`, `zh`).
  TextColumn get lang => text()();

  @override
  Set<Column> get primaryKey => {chatJid};
}

/// XEP-0171 translations received on a message, one row per language.
///
/// Keyed by the stored stanza id (origin-id when the sender published one),
/// the same address reactions use, so the row does not depend on the local
/// message id. Peertrans winners are also written here under the **parent**
/// stanza id (see [PeerTransCandidates]).
class MessageTranslations extends Table {
  TextColumn get chatJid => text()();
  TextColumn get stanzaId => text()();
  TextColumn get lang => text()();
  TextColumn get body => text()();
  TextColumn get sourceLang => text().withDefault(const Constant(''))();
  TextColumn get engine => text().withDefault(const Constant(''))();

  /// Peertrans provider nick (MUC) or localpart; empty for Direct / local-original.
  TextColumn get by => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {chatJid, stanzaId, lang};
}

/// One peertrans candidate before display-winner selection (`docs/src/content/docs/reference/protocols/peertrans.mdx`).
class PeerTransCandidates extends Table {
  TextColumn get chatJid => text()();

  /// Parent message id (MUC stanza-id or origin-id), i.e. `reply/@id`.
  TextColumn get parentId => text()();

  TextColumn get lang => text()();
  TextColumn get body => text()();
  IntColumn get priority => integer()();

  /// Bare sender JID (or MUC nick when real JID unknown).
  TextColumn get sender => text()();

  /// Stable id of the peertrans stanza (origin-id preferred).
  TextColumn get supplementId => text()();

  DateTimeColumn get timestamp => dateTime()();

  @override
  Set<Column> get primaryKey => {chatJid, supplementId, lang};
}

/// Peertrans that arrived before its parent message was stored.
class PendingPeerTrans extends Table {
  TextColumn get chatJid => text()();
  TextColumn get parentId => text()();
  TextColumn get lang => text()();
  TextColumn get body => text()();
  IntColumn get priority => integer()();
  TextColumn get sender => text()();
  TextColumn get supplementId => text()();
  DateTimeColumn get timestamp => dateTime()();

  @override
  Set<Column> get primaryKey => {chatJid, supplementId, lang};
}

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

  /// Absolute path of a downloaded/cached copy on this device, else empty.
  TextColumn get localPath => text().withDefault(const Constant(''))();

  /// True when this inbound group message highlighted us (nick match or MUC PM).
  ///
  /// Stored at insert time (Conversations detects at paint; Telegram stores
  /// `mentioned` on the message). Persistence means the bubble still marks
  /// the mention after a nick change, and the chat-list `@` badge can count
  /// without re-parsing every body.
  BoolColumn get mentionsMe => boolean().withDefault(const Constant(false))();
}

/// Roster cache + RFC 6121 version, persisted for roster versioning.
class RosterEntries extends Table {
  TextColumn get jid => text()();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get subscription => text().withDefault(const Constant('none'))();
  TextColumn get ask => text().withDefault(const Constant(''))();
  TextColumn get groups => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {jid};
}

/// One JID the user has blocked (XEP-0191).
///
/// Blocked on the server, so it is a *push* list rather than a local flag:
/// another of our own devices blocking someone has to take effect here too, and
/// a local flag would give the user the protection on one device and not the
/// other.
///
/// The server enforces nothing on our behalf — it still routes messages. What
/// blocking buys is that *we* stop acting as a reader and a signer for them,
/// which is the part that actually matters for a messenger.
class BlockedContacts extends Table {
  TextColumn get jid => text()();
  DateTimeColumn get blockedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {jid};
}

/// A subscription request awaiting a decision.
///
/// Both directions in one table, distinguished by [outgoing]: "somebody wants
/// to see my presence" and "I am waiting for somebody to let me see theirs" are
/// the same kind of row with opposite answers, and keeping them together means
/// the list screen can show both without two queries that might disagree.
class SubscriptionRequests extends Table {
  TextColumn get jid => text()();

  /// False for a request from somebody, true for one we sent.
  BoolColumn get outgoing => boolean().withDefault(const Constant(false))();

  DateTimeColumn get askedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {jid, outgoing};
}

/// A MUC invitation awaiting accept / decline (XEP-0045 / XEP-0249).
///
/// Separate from [SubscriptionRequests]: a room invite is not a presence
/// subscription, and the pending-requests screen needs both lists without
/// overloading one row type.
class RoomInvitations extends Table {
  /// Bare room JID.
  TextColumn get roomJid => text()();

  /// Inviter bare JID when known.
  TextColumn get fromJid => text().withDefault(const Constant(''))();

  TextColumn get password => text().withDefault(const Constant(''))();
  TextColumn get reason => text().withDefault(const Constant(''))();

  DateTimeColumn get invitedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {roomJid};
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

/// Single-row table holding the last roster version we saw.
class Meta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Persisted peer / own-other OMEMO identities (monocles `identities`).
///
/// One row per (bare JID, fingerprint). Trust and active/inactive live here so
/// the security UI and encrypt path do not depend on a live PEP fetch. Device
/// list sync flips [active]; missing from the announced list → inactive, never
/// deleted (so the user can still see and distrust old keys).
///
/// Not sealed private material — public fingerprint + local trust decision —
/// so it belongs in the account DB rather than the keystore blob.
class OmemoIdentities extends Table {
  /// Bare JID that published this identity key.
  TextColumn get bareJid => text()();

  /// Lowercase hex fingerprint without whitespace (classic IK or hybrid OMEMO2).
  TextColumn get fingerprint => text()();

  /// PEP device id last associated with this fingerprint.
  IntColumn get deviceId => integer()();

  /// True for the PQ OMEMO2 stack; false for legacy OMEMO.
  BoolColumn get omemo2 => boolean()();

  /// Gajim trust wire: `untrusted` / `undecided` / `blind` / `verified`
  TextColumn get trust => text()();

  /// Currently present on the peer's announced device list for this stack.
  BoolColumn get active => boolean()();

  /// Epoch ms when this row last transitioned inactive → active; 0 if never.
  IntColumn get lastActivation => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {bareJid, fingerprint};
}

/// monocles OMEMO2 PQ identity pin: (bare JID, classical IK hex) → `<pq-ik>`.
///
/// Never overwritten except by out-of-band hybrid fingerprint verification.
/// Handshake and bundle paths only [pinIfAbsent].
class Omemo2PqPins extends Table {
  /// Peer bare JID (lowercased).
  TextColumn get bareJid => text()();

  /// Lowercase hex of classical IK `serialize()` (33 bytes, leading `0x05`).
  TextColumn get classicalFingerprint => text()();

  /// Raw ML-DSA-87 verification key (2592 bytes).
  BlobColumn get pqIk => blob()();

  @override
  Set<Column> get primaryKey => {bareJid, classicalFingerprint};
}

/// A single resource may appear in multiple local albums.
class StickerResources extends Table {
  IntColumn get id => integer().autoIncrement()();
  BlobColumn get image => blob()();
  TextColumn get mime => text()();
  TextColumn get contentHash => text().unique()();
}

@UseRowClass(StickerAlbum)
class StickerAlbums extends Table {
  @override
  String get tableName => 'sticker_collections';
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
}

class StickerAlbumMembers extends Table {
  @override
  String get tableName => 'sticker_members';
  IntColumn get albumId =>
      integer().named('collection_id').references(StickerAlbums, #id)();
  IntColumn get resourceId => integer().references(StickerResources, #id)();
  IntColumn get position => integer()();
  @override
  Set<Column> get primaryKey => {albumId, resourceId};
}

/// One immutable resource can have different addresses by protocol, mode and room.
class StickerUploads extends Table {
  IntColumn get resourceId => integer().references(
    StickerResources,
    #id,
    onDelete: KeyAction.cascade,
  )();
  TextColumn get transport => text()();
  BoolColumn get asImage => boolean()();
  TextColumn get scope => text()();
  TextColumn get url => text()();
  DateTimeColumn get uploadedAt => dateTime()();
  TextColumn get fileInfo => text().nullable()();

  @override
  Set<Column> get primaryKey => {resourceId, transport, asImage, scope};
}

/// Pack manifests can use different digest algorithms for the same bytes.
class StickerAliases extends Table {
  TextColumn get digest => text()();
  IntColumn get resourceId => integer().references(
    StickerResources,
    #id,
    onDelete: KeyAction.cascade,
  )();
  @override
  Set<Column> get primaryKey => {digest};
}

/// Stores messages, room state and protocol records for one account.
@DriftDatabase(
  tables: [
    Chats,
    Messages,
    RosterEntries,
    BlockedContacts,
    PinnedMessages,
    ChatTranslateSettings,
    MessageTranslations,
    PeerTransCandidates,
    PendingPeerTrans,
    SubscriptionRequests,
    RoomInvitations,
    PendingCorrections,
    Reactions,
    Meta,
    OmemoIdentities,
    Omemo2PqPins,
    StickerResources,
    StickerAlbums,
    StickerAlbumMembers,
    StickerUploads,
    StickerAliases,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  // The account hub coalesces writes across sessions into a single sweep.
  void Function()? onCacheWrite;

  @override
  int get schemaVersion => accountSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (_) async {
      await customStatement('''CREATE TABLE IF NOT EXISTS avatar_cache (
        key TEXT PRIMARY KEY, revision TEXT NOT NULL, bytes BLOB NOT NULL
      )''');
      await customStatement(
        '''CREATE TRIGGER IF NOT EXISTS forget_sticker_resource
        AFTER DELETE ON sticker_resources BEGIN
        DELETE FROM sticker_uploads WHERE resource_id=OLD.id;
        DELETE FROM sticker_aliases WHERE resource_id=OLD.id; END''',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS avatar_size ON avatar_cache(length(bytes))',
      );
      await customStatement('''CREATE INDEX IF NOT EXISTS matrix_profile_size
        ON matrix_state(length(CAST(value AS BLOB)))
        WHERE $matrixProfileFilter''');
      await customStatement('''CREATE INDEX IF NOT EXISTS matrix_member_size
        ON matrix_state(length(CAST(value AS BLOB)))
        WHERE $matrixMemberFilter ''');
      await customStatement(
        'CREATE TABLE IF NOT EXISTS queued_files (conversation TEXT NOT NULL, token TEXT PRIMARY KEY, data BLOB NOT NULL)',
      );
      await customStatement(
        """CREATE TRIGGER IF NOT EXISTS forget_private_recipient
        AFTER DELETE ON messages WHEN OLD.incoming=0
        BEGIN DELETE FROM meta WHERE key='pm:'||OLD.stanza_id; END""",
      );
      // Local history belongs to the message row, never to its untrusted wire id.
      await customStatement('''CREATE TABLE IF NOT EXISTS message_history (
        id INTEGER PRIMARY KEY, message_id INTEGER NOT NULL,
        kind TEXT NOT NULL, value TEXT NOT NULL, stamp INTEGER NOT NULL)''');
      // Repeated imports and read markers look up a single room message.
      await customStatement(
        'CREATE INDEX IF NOT EXISTS message_room_id ON messages(chat_jid, room_stanza_id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS message_stanza_id ON messages(chat_jid, stanza_id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS history_message ON message_history(message_id)',
      );
      await customStatement(
        """CREATE TRIGGER IF NOT EXISTS remember_edit
        AFTER UPDATE OF body, edited_at ON messages
        WHEN NEW.edited_at IS NOT NULL AND NEW.body != OLD.body
        BEGIN INSERT INTO message_history(message_id,kind,value,stamp)
        VALUES(OLD.id,'edit',OLD.body,COALESCE(OLD.edited_at,OLD.timestamp)); END""",
      );
      await customStatement(
        """CREATE TRIGGER IF NOT EXISTS remember_status
        AFTER UPDATE OF send_status ON messages
        WHEN NEW.send_status != OLD.send_status AND OLD.incoming=0
        BEGIN INSERT INTO message_history(message_id,kind,value,stamp)
        VALUES(OLD.id,'status',NEW.send_status,CAST(strftime('%s','now') AS INTEGER)); END""",
      );
      await customStatement('''CREATE TRIGGER IF NOT EXISTS forget_history
        AFTER DELETE ON messages BEGIN
        DELETE FROM message_history WHERE message_id=OLD.id; END''');
    },
    onUpgrade: (m, from, to) => installSchema(this, () async {
      if (from > to) {
        throw StateError('Database version is newer than this app');
      }
      await m.addColumn(messages, messages.mucRoute);
      await m.addColumn(messages, messages.silentHistory);
      await m.addColumn(chats, chats.lastReadId);
      if (from >= 3) {
        // The legacy key was shared by all rooms and held only a nickname.
        // Preserve it for display, never as proof of who owns the nick now.
        await customStatement(
          '''UPDATE messages SET muc_route = (
          SELECT json_object('room', chat_jid, 'nick', value, 'identity', '')
          FROM meta WHERE key='pm:'||messages.stanza_id)
          WHERE incoming=0 AND chat_jid IN (SELECT jid FROM chats WHERE is_group=1)
          AND EXISTS (SELECT 1 FROM meta WHERE key='pm:'||messages.stanza_id)''',
        );
        return;
      }
      await m.createTable(stickerAlbums);
      await m.createTable(stickerAlbumMembers);
      await _createDefaultStickerAlbum();
      if (from == 1) {
        await m.createTable(stickerResources);
        await m.createTable(stickerUploads);
        await m.createTable(stickerAliases);
        await customStatement(
          '''INSERT INTO sticker_resources(id,image,mime,content_hash)
          SELECT id,image,mime,content_hash FROM stickers''',
        );
        for (final kind in ['plain', 'omemo', 'pq']) {
          await customStatement(
            '''INSERT INTO sticker_uploads
            (resource_id,transport,as_image,scope,url,uploaded_at)
            SELECT id,?,1,'',${kind}_url,${kind}_uploaded_at
            FROM stickers WHERE ${kind}_url != '' AND ${kind}_uploaded_at IS NOT NULL''',
            [kind],
          );
        }
      }
      final source = from == 1 ? 'stickers' : 'sticker_resources';
      await customStatement(
        '''INSERT INTO sticker_members(collection_id,resource_id,position)
        SELECT ?,id,position FROM $source WHERE position IS NOT NULL''',
        [defaultStickerAlbumId],
      );
      if (from == 1) {
        await customStatement('DROP TABLE stickers');
        await customStatement('DROP TABLE IF EXISTS sticker_cache');
      } else {
        await customStatement(
          'ALTER TABLE sticker_resources DROP COLUMN position',
        );
      }
    }),
    onCreate: (m) => installSchema(this, () async {
      await m.createAll();
      await _createDefaultStickerAlbum();
      for (final table in ['matrix_state', 'matrix_events']) {
        await customStatement(
          'CREATE TABLE $table ('
          'bucket TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, '
          'PRIMARY KEY(bucket,key)) WITHOUT ROWID',
        );
      }
      await customStatement(
        'CREATE INDEX conversation_order ON chats '
        '(archived, pinned DESC, last_activity DESC, jid)',
      );
      await customStatement(
        'CREATE INDEX timeline_order ON messages '
        '(chat_jid, timestamp, id)',
      );
    }),
  );

  Future<void> storeQueuedFile(String id, String token, Uint8List bytes) =>
      customStatement(
        'INSERT INTO queued_files(conversation,token,data) VALUES (?,?,?)',
        [id, token, bytes],
      );
  Future<Uint8List?> queuedFile(String id, String token) async =>
      (await customSelect(
        'SELECT data FROM queued_files WHERE conversation=? AND token=?',
        variables: [Variable.withString(id), Variable.withString(token)],
      ).getSingleOrNull())?.read<Uint8List>('data');

  Future<void> removeQueuedFile(String id, String token) => customStatement(
    'DELETE FROM queued_files WHERE conversation=? AND token=?',
    [id, token],
  );

  Future<void> clearOutbox(String id) async {
    await deleteMetaValue('outbox:$id');
    await deleteMetaValue('scheduled:$id');
    await customStatement('DELETE FROM queued_files WHERE conversation=?', [
      id,
    ]);
  }

  /// Removes one queued outbox item and its stored attachment atomically.
  ///
  /// Malformed queue JSON is left untouched for inspection. The outbox
  /// transport and failed-message discard both use this so a discarded message
  /// can never be resurrected by a later reconnect.
  Future<void> removeOutboxEntry(String chatJid, String token) =>
      transaction(() => _removeOutboxEntry(chatJid, token));

  Future<void> _removeOutboxEntry(String chatJid, String token) async {
    final key = 'outbox:$chatJid';
    final raw = await metaValue(key);
    if (raw == null) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! List) return;
    var removed = false;
    final kept = <Object?>[];
    for (final item in decoded) {
      if (!removed && item is Map && item['id'] == token) {
        removed = true;
        if (item['file'] == true) await removeQueuedFile(chatJid, token);
      } else {
        kept.add(item);
      }
    }
    if (!removed) return;
    if (kept.isEmpty) {
      await deleteMetaValue(key);
    } else {
      await setMetaValue(key, jsonEncode(kept));
    }
  }

  Future<List<({String kind, String value, DateTime at})>> messageHistory(
    int id,
  ) async {
    final rows = await customSelect(
      'SELECT kind,value,stamp FROM message_history WHERE message_id=? ORDER BY id',
      variables: [Variable.withInt(id)],
    ).get();
    return [
      for (final row in rows)
        (
          kind: row.read<String>('kind'),
          value: row.read<String>('value'),
          at: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('stamp') * 1000,
          ),
        ),
    ];
  }

  /// Update exactly the row resolved in the target conversation.
  Future<int> updateMessageRow(int id, MessagesCompanion changes) =>
      (update(messages)..where((m) => m.id.equals(id))).write(changes);

  // Sender-chosen ids alone cannot identify the author of an out-of-order edit.
  String _pendingKey(String author, String id) => jsonEncode([author, id]);

  /// Holds a correction until the original message arrives.
  Future<void> upsertPendingCorrection({
    required String chatJid,
    required String targetId,
    required String author,
    required String body,
    required String encMode,
    required DateTime correctedAt,
  }) {
    return into(pendingCorrections).insertOnConflictUpdate(
      PendingCorrectionsCompanion.insert(
        chatJid: chatJid,
        targetId: _pendingKey(author, targetId),
        body: body,
        encMode: Value(encMode),
        correctedAt: Value(correctedAt),
      ),
    );
  }

  /// The correction waiting for [targetId], or null.
  ///
  /// Exposed because the failure worth testing for is a held correction being
  /// silently dropped, which leaves a permanently stale message on screen.
  Future<PendingCorrection?> pendingCorrection(
    String chatJid,
    String targetId, {
    String author = 'me',
  }) =>
      (select(pendingCorrections)..where(
            (p) =>
                p.chatJid.equals(chatJid) &
                p.targetId.equals(_pendingKey(author, targetId)),
          ))
          .getSingleOrNull();

  /// Drops a held correction, once it has been applied.
  Future<void> clearPendingCorrection(
    String chatJid,
    String targetId,
    String author,
  ) async {
    await (delete(pendingCorrections)..where(
          (p) =>
              p.chatJid.equals(chatJid) &
              p.targetId.equals(_pendingKey(author, targetId)),
        ))
        .go();
  }

  /// Records one reactor's full set of emojis on [targetId].
  ///
  /// A reaction broadcast is the *complete* list from that reactor, not a
  /// delta — replacing the set rather than merging is what makes "I took my
  /// reaction back" work. Merging would leave the old row behind forever and
  /// the sender would keep showing a reaction its owner withdrew.
  Future<void> setReactions({
    required String chatJid,
    required String targetId,
    required String reactor,
    required List<String> emojis,
    DateTime? at,
  }) async {
    final stamp = at ?? DateTime.now();
    Expression<bool> matches(Reactions r) =>
        r.chatJid.equals(chatJid) &
        r.targetId.equals(targetId) &
        r.reactor.equals(reactor);
    await transaction(() async {
      final newer =
          await (select(reactions)
                ..where(matches)
                ..where((r) => r.reactedAt.isBiggerThanValue(stamp))
                ..limit(1))
              .getSingleOrNull();
      if (newer != null) return;
      await (delete(reactions)..where(matches)).go();
      // Keep the withdrawal time so an older archive page cannot restore it.
      final current = emojis.where((emoji) => emoji.isNotEmpty).toSet();
      if (current.isEmpty) current.add('');
      for (final emoji in current) {
        await into(reactions).insert(
          ReactionsCompanion.insert(
            chatJid: chatJid,
            targetId: targetId,
            emoji: emoji,
            reactor: reactor,
            reactedAt: Value(stamp),
          ),
          mode: InsertMode.insertOrIgnore,
        );
      }
    });
  }

  /// One emoji's reactors, grouped for display.
  ///
  /// Sorted by count so the common reaction leads, which is the order every
  /// other client uses and the one a user reads fastest.
  Future<List<({String emoji, Set<String> reactors, bool mine})>>
  reactionGroups(
    String chatJid,
    String targetId, {
    required String myJid,
  }) async {
    final rows = await allReactions(chatJid, targetId);
    final byEmoji = <String, Set<String>>{};
    final mine = <String>{};
    for (final row in rows) {
      (byEmoji[row.emoji] ??= {}).add(row.reactor);
      if (row.reactor == myJid) mine.add(row.emoji);
    }
    final groups = byEmoji.entries
        .map(
          (e) => (emoji: e.key, reactors: e.value, mine: mine.contains(e.key)),
        )
        .toList();
    groups.sort((a, b) {
      final byCount = b.reactors.length.compareTo(a.reactors.length);
      // Ties break on the emoji itself so the order is stable across rebuilds
      // rather than depending on which reaction arrived first.
      return byCount != 0 ? byCount : a.emoji.compareTo(b.emoji);
    });
    return groups;
  }

  /// Every reaction on [targetId], for storage tests and diagnostics.
  Future<List<Reaction>> allReactions(String chatJid, String targetId) =>
      (select(reactions)..where(
            (r) =>
                r.chatJid.equals(chatJid) &
                r.targetId.equals(targetId) &
                r.emoji.equals('').not(),
          ))
          .get();

  /// A plaintext warning is acknowledged until the next track selection.
  Future<bool> plaintextAcknowledged(String chatJid) async =>
      await metaValue('plaintext_ack:$chatJid') == '1';

  Future<void> acknowledgePlaintext(String chatJid) =>
      setMetaValue('plaintext_ack:$chatJid', '1');

  /// The track the user chose for [chatJid], or null to use the global
  /// default.
  Future<Track?> trackOverride(String chatJid) async {
    final row = (await (select(
      chats,
    )..where((c) => c.jid.equals(chatJid))).getSingleOrNull())?.trackOverride;
    if (row == null || row.isEmpty) return null;
    return Track.fromStored(row);
  }

  /// Save the override and re-arm the plaintext warning atomically.
  /// A null override restores the global default.
  Future<void> setTrackOverride(String chatJid, Track? track) =>
      transaction(() async {
        final value = Value(track?.stored ?? '');
        await into(chats).insert(
          ChatsCompanion(
            jid: Value(chatJid),
            trackOverride: value,
            lastActivity: Value(chatActivityEpoch),
          ),
          onConflict: DoUpdate((_) => ChatsCompanion(trackOverride: value)),
        );
        await deleteMetaValue('plaintext_ack:$chatJid');
      });

  Future<List<RosterEntry>> allRosterEntries() => (select(rosterEntries)).get();

  /// Bare JIDs of MODE_MULTI chats. Contacts must not list these.
  Future<Set<String>> groupChatJids() async {
    final rows = await (select(
      chats,
    )..where((c) => c.isGroup.equals(true))).get();
    return {for (final c in rows) c.jid};
  }

  /// Live roster for the Contacts tab (RFC 6121 pushes land in [commitRosterRows]).
  /// A contact becomes a room as soon as discovery resolves its address.
  /// Both tables must invalidate this stream, even without a roster push.
  Stream<List<RosterEntry>> watchContacts() {
    final query = select(rosterEntries).join([
      leftOuterJoin(
        chats,
        chats.jid.equalsExp(rosterEntries.jid),
        useColumns: false,
      ),
    ])..where(chats.jid.isNull() | chats.isGroup.equals(false));
    return query.watch().map(
      (rows) => [for (final row in rows) row.readTable(rosterEntries)],
    );
  }

  /// Records that the server refused the message sent with [stanzaId].
  ///
  /// Returns true when a row was updated, so a caller can tell whether the
  /// failure belonged to a message it still holds.
  Future<bool> markDeliveryFailure(
    String chatJid,
    String stanzaId,
    String reason,
  ) async =>
      await updateSendStatus(
        chatJid,
        stanzaId,
        MessageSendStatus.sendFailed,
        deliveryError: reason,
      ) >
      0;

  /// One contact's subscription state, for the "will this be delivered?"
  /// hint.
  Future<RosterEntry?> rosterEntry(String jid) => (select(
    rosterEntries,
  )..where((r) => r.jid.equals(jid))).getSingleOrNull();

  /// Meta key: the chat's MAM archive has no messages older than what we hold.
  static String mamOlderExhaustedKey(String chatJid) =>
      'mam_older_exhausted:${chatJid.trim().toLowerCase()}';

  Future<bool> mamOlderExhausted(String chatJid) async =>
      (await metaValue(mamOlderExhaustedKey(chatJid))) == '1';

  Future<void> setMamOlderExhausted(String chatJid, bool exhausted) {
    final key = mamOlderExhaustedKey(chatJid);
    if (!exhausted) return deleteMetaValue(key);
    return setMetaValue(key, '1');
  }

  /// Whether we have sent at least one message in the chat with [chatJid]
  /// (Conversations `conversation.sentMessagesCount() > 0`).
  Future<bool> hasSentMessagesTo(String chatJid) async {
    final row =
        await (select(messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.incoming.equals(false),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  Future<String?> metaValue(String key) async {
    final row = await (select(
      meta,
    )..where((m) => m.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  // XMPP presence is ephemeral. Keep a bounded local log outside messages.
  static const _activityPrefix = 'roomActivity:';

  // Older XMPP logs used joined/left for presence and member/unaffiliated
  // for membership. Keep those records readable across log rewrites.
  static String _activityKey(RoomActivityKind kind) => switch (kind) {
    RoomActivityKind.joined => 'member',
    RoomActivityKind.left => 'unaffiliated',
    RoomActivityKind.member => 'regularMember',
    _ => kind.name,
  };

  static final _activityKinds = {
    for (final kind in RoomActivityKind.values) _activityKey(kind): kind,
    'joined': RoomActivityKind.online,
    'left': RoomActivityKind.offline,
  };

  List<RoomActivity> _activities(String? raw) {
    if (raw == null) return [];
    final result = <RoomActivity>[];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return result;
      for (final row in data) {
        if (row case [String kind, int time, String name, String value]) {
          final type = _activityKinds[kind];
          if (type == null || time.abs() > 8640000000000000) continue;
          result.add(
            RoomActivity(
              type,
              DateTime.fromMillisecondsSinceEpoch(time),
              name: name,
              value: value,
            ),
          );
        }
      }
    } on FormatException {
      return [];
    }
    return result;
  }

  Future<void> _saveActivities(String key, List<RoomActivity> entries) =>
      entries.isEmpty
      ? deleteMetaValue(key)
      : setMetaValue(
          key,
          jsonEncode([
            for (final e in entries)
              [
                _activityKey(e.kind),
                e.at.millisecondsSinceEpoch,
                e.name,
                e.value,
              ],
          ]),
        );

  Stream<List<RoomActivity>> watchRoomActivity(String room) =>
      watchMetaValue('$_activityPrefix$room').map(_activities);

  static const _destroyedPrefix = 'destroyedRoom:';

  Future<Set<String>> destroyedRooms() async => {
    for (final row in await metaEntriesWithPrefix(_destroyedPrefix))
      row.key.substring(_destroyedPrefix.length),
  };

  Future<bool> roomDestroyed(String jid) async =>
      await metaValue('$_destroyedPrefix$jid') != null;

  Future<void> markRoomDestroyed(String jid) async {
    await clearRoomNick(jid);
    await setMetaValue('$_destroyedPrefix$jid', '1');
  }

  Future<void> clearRoomDestroyed(String jid) =>
      deleteMetaValue('$_destroyedPrefix$jid');

  Future<void> recordRoomActivity(String room, List<RoomActivity> events) =>
      transaction(() async {
        if (events.any((event) => event.kind == RoomActivityKind.destroyed)) {
          await markRoomDestroyed(room);
        }
        final key = '$_activityPrefix$room';
        final entries = _activities(await metaValue(key));
        // Keep same-time events in stanza order in one timeline update.
        for (final event in events) {
          final index = entries.indexWhere((e) => e.at.isAfter(event.at));
          entries.insert(index < 0 ? entries.length : index, event);
        }
        if (entries.length > 100) entries.removeRange(0, entries.length - 100);
        await _saveActivities(key, entries);
      });

  Stream<String?> watchMetaValue(String key) =>
      (select(meta)..where((m) => m.key.equals(key)))
          .watchSingleOrNull()
          .map((row) => row?.value)
          .distinct();

  Future<void> setMetaValue(String key, String value) async {
    await into(meta).insertOnConflictUpdate(
      MetaCompanion(key: Value(key), value: Value(value)),
    );
  }

  Future<void> deleteMetaValue(String key) async {
    await (delete(meta)..where((m) => m.key.equals(key))).go();
  }

  Future<({String revision, Uint8List bytes})?> cachedAvatar(String key) async {
    final row = await customSelect(
      'SELECT revision, bytes FROM avatar_cache WHERE key=?',
      variables: [Variable.withString(key)],
    ).getSingleOrNull();
    if (row == null) return null;
    return (
      revision: row.read<String>('revision'),
      bytes: row.read<Uint8List>('bytes'),
    );
  }

  Future<void> forgetAvatar(String key) =>
      customStatement('DELETE FROM avatar_cache WHERE key=?', [key]);

  Future<void> storeThumbnail(
    String key,
    String revision,
    Uint8List bytes,
  ) async {
    await customStatement(
      'INSERT OR REPLACE INTO avatar_cache(key,revision,bytes) VALUES (?,?,?)',
      [key, revision, bytes],
    );
    onCacheWrite?.call();
  }

  /// Saved MUC display roster, keyed by lowercased bare room JID.
  static const roomMembersPrefix = 'room_members:';

  static String roomMembersKey(String roomJid) =>
      '$roomMembersPrefix${roomJid.trim().toLowerCase()}';

  Future<String?> roomDescription(String jid) =>
      metaValue('room_description:$jid');

  Future<void> saveRoomDescription(String jid, String description) async {
    if (description.isEmpty) return deleteMetaValue('room_description:$jid');
    await setMetaValue('room_description:$jid', description);
    onCacheWrite?.call();
  }

  Future<void> saveRoomMembers(String roomJid, String json) async {
    await setMetaValue(roomMembersKey(roomJid), json);
    onCacheWrite?.call();
  }

  /// Lowercased bare room JID → encoded occupant list.
  Future<Map<String, String>> roomMemberBlobs() async {
    final rows = await metaEntriesWithPrefix(roomMembersPrefix);
    return {
      for (final row in rows)
        row.key.substring(roomMembersPrefix.length): row.value,
    };
  }

  Stream<List<MetaData>> watchScheduledMessages() =>
      (select(meta)..where((m) => m.key.like('scheduled:%'))).watch();

  /// Compare literally, including underscores in keys such as room_members:.
  Future<List<MetaData>> metaEntriesWithPrefix(String prefix) {
    return (select(
      meta,
    )..where((m) => m.key.substr(1, prefix.runes.length).equals(prefix))).get();
  }

  Future<String?> rosterVersion() async {
    final row = await (select(
      meta,
    )..where((m) => m.key.equals('roster_version'))).getSingleOrNull();
    return row?.value;
  }

  /// A cached version also covers unchanged rosters from earlier releases.
  /// Servers without versioning can return a complete but empty roster.
  Stream<bool> watchRosterReady() {
    const keys = ['roster_version', 'roster_fetched', 'roster_evicted'];
    return (select(meta)..where((m) => m.key.isIn(keys)))
        .watch()
        .map(
          (rows) =>
              rows.isNotEmpty && !rows.any((r) => r.key == 'roster_evicted'),
        )
        .distinct();
  }

  /// Applies one roster commit atomically (companions already mapped).
  Future<void> commitRosterRows({
    required String? version,
    required List<String> removed,
    required List<RosterEntriesCompanion> upserts,
  }) async {
    await transaction(() async {
      if (removed.isNotEmpty) {
        await (delete(rosterEntries)..where((r) => r.jid.isIn(removed))).go();
      }
      if (upserts.isNotEmpty) onCacheWrite?.call();
      for (final row in upserts) {
        await into(rosterEntries).insertOnConflictUpdate(row);
      }
      if (upserts.isNotEmpty) await resolveGrantedSubscriptions();
      if (version == null) {
        if (await rosterVersion() != null) {
          await setMetaValue('roster_fetched', '1');
          await deleteMetaValue('roster_version');
        }
      } else {
        await into(meta).insertOnConflictUpdate(
          MetaCompanion(
            key: const Value('roster_version'),
            value: Value(version),
          ),
        );
      }
    });
  }

  /// Chat list, newest activity first. `jid` breaks ties because drift
  /// stores DateTime at second precision.
  /// The chat list, in the order the user sees it.
  ///
  /// Pinned first, then most recent. The tiebreaker on jid matters more than it
  /// looks: two conversations with the same last-activity second would otherwise
  /// swap places between rebuilds, which reads as the list jittering.
  JoinedSelectStatement<$MetaTable, MetaData> _requestJids() => selectOnly(meta)
    ..addColumns([meta.value])
    ..where(meta.key.like('request:%'));

  Future<bool> trustedContact(String jid) async =>
      await rosterEntry(jid) != null || await metaValue('trusted:$jid') == '1';

  Future<bool> knownPeer(String jid) async =>
      await trustedContact(jid) || await hasSentMessagesTo(jid);

  Future<void> reviewPeer(String jid) => into(meta).insert(
    MetaCompanion(key: Value('request:$jid'), value: Value(jid)),
    mode: InsertMode.insertOrIgnore,
  );

  Future<List<String>> resolveMessageRequest(
    String jid, {
    required bool accept,
  }) => transaction(() async {
    if (await metaValue('request:$jid') != jid) return <String>[];
    await deleteMetaValue('request:$jid');
    if (accept) {
      await setMetaValue('trusted:$jid', '1');
    } else if (!await knownPeer(jid)) {
      return (await deleteChat(jid)).paths;
    }
    return <String>[];
  });

  Stream<List<Chat>> watchChats({
    bool requestsOnly = false,
    bool includeArchived = false,
    bool archivedOnly = false,
  }) {
    final query = select(chats)
      ..orderBy([
        (c) => OrderingTerm.desc(c.pinned),
        (c) => OrderingTerm.desc(c.lastActivity),
        (c) => OrderingTerm.asc(c.jid),
      ]);
    final pending = _requestJids();
    query.where(
      (c) =>
          requestsOnly ? c.jid.isInQuery(pending) : c.jid.isNotInQuery(pending),
    );
    // Applied conditionally rather than as a Dart bool folded into the SQL
    // expression: `includeArchived || !archived` makes the query depend on a
    // value that is not in the database, so the same stream cannot serve both
    // lists and the two can drift apart.
    if (archivedOnly) {
      query.where((c) => c.archived.equals(true));
    } else if (!includeArchived) {
      query.where((c) => c.archived.equals(false));
    }
    return query.watch();
  }

  /// Archived conversations only.
  ///
  /// A separate method rather than a flag on [watchChats], because "the
  /// archive" is a place the user goes and "everything" is not; a caller that
  /// has to remember which combination of flags means what is how the archive
  /// ends up showing the whole chat list.
  Stream<List<Chat>> watchArchivedChats() =>
      watchChats(includeArchived: true, archivedOnly: true);

  /// Approvals may arrive on a different device or while this one is offline.
  /// Keep requests in the opposite direction when only one side was granted.
  Future<void> resolveGrantedSubscriptions() async {
    final roster = rosterEntries;
    final requests = subscriptionRequests;
    final granted = selectOnly(roster)
      ..addColumns([roster.jid])
      ..where(
        roster.jid.equalsExp(requests.jid) &
            (roster.subscription.equals('both') |
                (requests.outgoing & roster.subscription.equals('to')) |
                (requests.outgoing.not() & roster.subscription.equals('from'))),
      );
    await (delete(requests)..where((_) => existsQuery(granted))).go();
  }

  /// Every pending subscription request, newest first.
  Stream<List<SubscriptionRequest>> watchSubscriptionRequests() => (select(
    subscriptionRequests,
  )..orderBy([(r) => OrderingTerm.desc(r.askedAt)])).watch();

  /// Records that [jid] asked to subscribe.
  ///
  /// Idempotent: the server re-sends the request, and a second row would show
  /// the user two requests from the same person to decide on.
  Future<void> addIncomingRequest(String jid) async {
    await into(subscriptionRequests).insert(
      SubscriptionRequestsCompanion.insert(jid: jid),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// Records that we asked [jid] to let us see their presence.
  Future<void> addOutgoingRequest(String jid) async {
    await into(subscriptionRequests).insert(
      SubscriptionRequestsCompanion.insert(
        jid: jid,
        outgoing: const Value(true),
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// Records that [jid]'s request was answered, in either direction.
  Future<void> resolveRequest(String jid, {required bool outgoing}) async {
    await (delete(
      subscriptionRequests,
    )..where((r) => r.jid.equals(jid) & r.outgoing.equals(outgoing))).go();
  }

  /// True when [jid] has asked to subscribe to us (Conversations
  /// `Contact.Options.PENDING_SUBSCRIPTION_REQUEST`).
  Future<bool> hasIncomingSubscriptionRequest(String jid) async {
    final row =
        await (select(subscriptionRequests)
              ..where((r) => r.jid.equals(jid) & r.outgoing.equals(false)))
            .getSingleOrNull();
    return row != null;
  }

  Stream<List<RoomInvitation>> watchRoomInvitations() => (select(
    roomInvitations,
  )..orderBy([(r) => OrderingTerm.desc(r.invitedAt)])).watch();

  /// Upserts a pending room invitation (re-invites refresh the row).
  Future<void> upsertRoomInvitation({
    required String roomJid,
    required String fromJid,
    String password = '',
    String reason = '',
  }) async {
    await into(roomInvitations).insertOnConflictUpdate(
      RoomInvitationsCompanion.insert(
        roomJid: roomJid,
        fromJid: Value(fromJid),
        password: Value(password),
        reason: Value(reason),
        invitedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> removeRoomInvitation(String roomJid) async {
    await (delete(
      roomInvitations,
    )..where((r) => r.roomJid.equals(roomJid))).go();
  }

  /// Classic OMEMO device ids this installation has published.
  Future<Set<int>> publishedOmemoDeviceIds() =>
      _publishedDeviceIds('omemo_published_ids');

  Future<void> savePublishedOmemoDeviceIds(Set<int> ids) =>
      setMetaValue('omemo_published_ids', ids.join(','));

  /// OMEMO2 / PQ device ids this installation has published.
  Future<Set<int>> publishedPqDeviceIds() =>
      _publishedDeviceIds('omemo2_published_ids');

  Future<void> savePublishedPqDeviceIds(Set<int> ids) =>
      setMetaValue('omemo2_published_ids', ids.join(','));

  Future<Set<int>> _publishedDeviceIds(String metaKey) async {
    final raw = await metaValue(metaKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      return raw
          .split(',')
          .map((s) => int.tryParse(s.trim()))
          .whereType<int>()
          .toSet();
    } catch (_) {
      return const {};
    }
  }

  /// Stores [nickname] as [chatJid]'s display name, or clears it when null.
  ///
  /// A row that does not exist yet is created, the same way pinning a chat
  /// before its first message is. The value is [LocalNickname.encode]; an
  /// empty column means unset, so a later roster or bookmark sync can still
  /// supply [Chats.title].
  Future<void> setLocalNickname(String chatJid, LocalNickname? nickname) async {
    final value = nickname?.encode() ?? '';
    final changed = await (update(chats)..where((c) => c.jid.equals(chatJid)))
        .write(ChatsCompanion(localNickname: Value(value)));
    if (changed != 0) return;
    await upsertChat(chatJid);
    await (update(chats)..where((c) => c.jid.equals(chatJid))).write(
      ChatsCompanion(localNickname: Value(value)),
    );
  }

  /// Stores [raw] as [chatJid]'s appearance, or clears it when null.
  ///
  /// Cleared rather than stored as the default encoding: a row of defaults is a
  /// list of conversations that once had a setting, which is not a thing, and it
  /// would stop a later change of the app's own defaults from reaching them.
  Future<void> setChatAppearance(String chatJid, String? raw) async {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) {
      await (update(chats)..where((c) => c.jid.equals(chatJid))).write(
        const ChatsCompanion(appearance: Value('')),
      );
      return;
    }
    final changed = await (update(chats)..where((c) => c.jid.equals(chatJid)))
        .write(ChatsCompanion(appearance: Value(value)));
    if (changed == 0) {
      // Appearance set before the conversation has a row — the same case as
      // pinning a chat that has never had a message.
      await upsertChat(chatJid);
      await (update(chats)..where((c) => c.jid.equals(chatJid))).write(
        ChatsCompanion(appearance: Value(value)),
      );
    }
  }

  /// Auto-translate target for [chatJid], or null when the feature is off.
  Future<String?> chatAutoTranslate(String chatJid) async {
    final setting = await (select(
      chatTranslateSettings,
    )..where((s) => s.chatJid.equals(chatJid))).getSingleOrNull();
    final lang = setting?.lang.trim() ?? '';
    return lang.isEmpty ? null : lang;
  }

  /// Stores one target language. A null or empty [lang] turns the feature off.
  Future<void> setChatAutoTranslate({
    required String chatJid,
    required String? lang,
  }) async {
    final stored = lang?.trim().toLowerCase() ?? '';
    await transaction(() async {
      await upsertChat(chatJid);
      await (delete(
        chatTranslateSettings,
      )..where((s) => s.chatJid.equals(chatJid))).go();
      if (stored.isEmpty) return;
      await into(chatTranslateSettings).insert(
        ChatTranslateSettingsCompanion.insert(chatJid: chatJid, lang: stored),
      );
    });
  }

  Stream<List<MessageTranslation>> watchMessageTranslations(String chatJid) {
    return (select(
      messageTranslations,
    )..where((t) => t.chatJid.equals(chatJid))).watch();
  }

  /// Writes [rows] for one message, leaving a locally kept original in place.
  ///
  /// Other language rows for this stanza are replaced, so a later copy of the
  /// same message (a reflection, a carbon, an archive) can fill in
  /// translations without erasing the text the user typed.
  Future<void> upsertInboundTranslations({
    required String chatJid,
    required String stanzaId,
    required List<
      ({String lang, String body, String sourceLang, String engine})
    >
    rows,
    required String keepLang,
  }) {
    return transaction(() async {
      if (stanzaId.isEmpty || rows.isEmpty) return;
      await (delete(messageTranslations)..where(
            (t) =>
                t.chatJid.equals(chatJid) &
                t.stanzaId.equals(stanzaId) &
                t.lang.equals(keepLang).not(),
          ))
          .go();
      final fresh = [
        for (final row in rows)
          if (row.lang != keepLang &&
              row.lang.isNotEmpty &&
              row.body.trim().isNotEmpty)
            row,
      ];
      if (fresh.isEmpty) return;
      await batch((b) {
        b.insertAll(messageTranslations, [
          for (final row in fresh)
            MessageTranslationsCompanion.insert(
              chatJid: chatJid,
              stanzaId: stanzaId,
              lang: row.lang,
              body: row.body,
              sourceLang: Value(row.sourceLang),
              engine: Value(row.engine),
            ),
        ]);
      });
    });
  }

  /// Replaces every translation stored for one message.
  Future<void> replaceMessageTranslations({
    required String chatJid,
    required String stanzaId,
    required List<
      ({String lang, String body, String sourceLang, String engine})
    >
    rows,
  }) {
    return transaction(() async {
      if (stanzaId.isEmpty) return;
      await deleteTranslations(chatJid, stanzaId);
      if (rows.isEmpty) return;
      await batch((b) {
        b.insertAll(messageTranslations, [
          for (final row in rows)
            MessageTranslationsCompanion.insert(
              chatJid: chatJid,
              stanzaId: stanzaId,
              lang: row.lang,
              body: row.body,
              sourceLang: Value(row.sourceLang),
              engine: Value(row.engine),
            ),
        ]);
      });
    });
  }

  /// Upserts one peertrans candidate and returns all candidates for that parent/lang.
  Future<List<PeerTransCandidate>> upsertPeerTransCandidate({
    required String chatJid,
    required String parentId,
    required String lang,
    required String body,
    required int priority,
    required String sender,
    required String supplementId,
    required DateTime timestamp,
  }) async {
    if (chatJid.isEmpty ||
        parentId.isEmpty ||
        lang.isEmpty ||
        supplementId.isEmpty ||
        body.trim().isEmpty) {
      return const [];
    }
    await into(peerTransCandidates).insertOnConflictUpdate(
      PeerTransCandidatesCompanion.insert(
        chatJid: chatJid,
        parentId: parentId,
        lang: lang,
        body: body,
        priority: priority,
        sender: sender,
        supplementId: supplementId,
        timestamp: timestamp,
      ),
    );
    return (select(peerTransCandidates)..where(
          (t) =>
              t.chatJid.equals(chatJid) &
              t.parentId.equals(parentId) &
              t.lang.equals(lang),
        ))
        .get();
  }

  /// Candidates for [parentId] from a given [sender] (same-sender first-wins).
  Future<List<PeerTransCandidate>> peerTransCandidatesForSender({
    required String chatJid,
    required String parentId,
    required String lang,
    required String sender,
  }) {
    return (select(peerTransCandidates)..where(
          (t) =>
              t.chatJid.equals(chatJid) &
              t.parentId.equals(parentId) &
              t.lang.equals(lang) &
              t.sender.equals(sender),
        ))
        .get();
  }

  Future<PeerTransCandidate?> peerTransBySupplementId(
    String chatJid,
    String supplementId,
    String lang,
  ) {
    return (select(peerTransCandidates)..where(
          (t) =>
              t.chatJid.equals(chatJid) &
              t.supplementId.equals(supplementId) &
              t.lang.equals(lang),
        ))
        .getSingleOrNull();
  }

  Future<void> storePendingPeerTrans({
    required String chatJid,
    required String parentId,
    required String lang,
    required String body,
    required int priority,
    required String sender,
    required String supplementId,
    required DateTime timestamp,
  }) {
    return into(pendingPeerTrans).insert(
      PendingPeerTransCompanion.insert(
        chatJid: chatJid,
        parentId: parentId,
        lang: lang,
        body: body,
        priority: priority,
        sender: sender,
        supplementId: supplementId,
        timestamp: timestamp,
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<List<PendingPeerTran>> takePendingPeerTransForParent({
    required String chatJid,
    required String parentId,
  }) {
    return transaction(() async {
      final rows =
          await (select(pendingPeerTrans)..where(
                (t) => t.chatJid.equals(chatJid) & t.parentId.equals(parentId),
              ))
              .get();
      if (rows.isNotEmpty) {
        await (delete(pendingPeerTrans)..where(
              (t) => t.chatJid.equals(chatJid) & t.parentId.equals(parentId),
            ))
            .go();
      }
      return rows;
    });
  }

  /// Writes the peertrans display winner into [messageTranslations].
  ///
  /// [parentId] is the XEP-0461 reply id (often the MUC room stanza-id). The
  /// row is keyed by the parent's stored [Messages.stanzaId] (usually
  /// origin-id), which is what the chat UI looks up.
  Future<void> applyPeerTransWinner({
    required String chatJid,
    required String parentId,
    required String lang,
    required String? body,
    String sourceLang = '',
    String engine = 'peertrans',
    String by = '',
  }) {
    return transaction(() async {
      final parent = await messageAddressedInChat(chatJid, parentId);
      final key = (parent != null && parent.stanzaId.isNotEmpty)
          ? parent.stanzaId
          : parentId;
      await (delete(messageTranslations)..where(
            (t) =>
                t.chatJid.equals(chatJid) &
                t.stanzaId.equals(key) &
                t.lang.equals(lang),
          ))
          .go();
      // Drop a stale row keyed by the raw reply id when it differs from [key]
      // (pre-fix writes used the room stanza-id directly).
      if (key != parentId) {
        await (delete(messageTranslations)..where(
              (t) =>
                  t.chatJid.equals(chatJid) &
                  t.stanzaId.equals(parentId) &
                  t.lang.equals(lang),
            ))
            .go();
      }
      if (body == null || body.trim().isEmpty) return;
      await into(messageTranslations).insert(
        MessageTranslationsCompanion.insert(
          chatJid: chatJid,
          stanzaId: key,
          lang: lang,
          body: body,
          sourceLang: Value(sourceLang),
          engine: Value(engine.isEmpty ? 'peertrans' : engine),
          by: Value(by),
        ),
      );
    });
  }

  /// Translations are keyed by the stored origin id, even for room messages.
  /// An edit or retraction invalidates both the displayed translation and
  /// the candidates that could otherwise restore it during the next vote.
  Future<void> invalidateMessageTranslations(Message row) async {
    final ids = {row.stanzaId, row.roomStanzaId}..remove('');
    if (ids.isEmpty) return;
    await (delete(
      messageTranslations,
    )..where((t) => t.chatJid.equals(row.chatJid) & t.stanzaId.isIn(ids))).go();
    await (delete(
      peerTransCandidates,
    )..where((t) => t.chatJid.equals(row.chatJid) & t.parentId.isIn(ids))).go();
    await (delete(
      pendingPeerTrans,
    )..where((t) => t.chatJid.equals(row.chatJid) & t.parentId.isIn(ids))).go();
  }

  Future<void> deleteTranslations(String chatJid, String eventId) async {
    if (eventId.isEmpty) return;
    await (delete(
          messageTranslations,
        )..where((t) => t.chatJid.equals(chatJid) & t.stanzaId.equals(eventId)))
        .go();
  }

  // The page can reopen while the original composer is still handing off
  // its draft. Wait for the local transaction, never for XMPP delivery.
  final _draftHandoffs = <String, Set<Completer<void>>>{};

  void Function() beginDraftHandoff(String chatJid) {
    final done = Completer<void>();
    final pending = _draftHandoffs.putIfAbsent(chatJid, () => {});
    pending.add(done);
    return () {
      if (!pending.remove(done)) return;
      if (pending.isEmpty) _draftHandoffs.remove(chatJid);
      done.complete();
    };
  }

  Future<void> _awaitDraftHandoff(String chatJid) async {
    while (_draftHandoffs.containsKey(chatJid)) {
      await _draftHandoffs[chatJid]!.first.future;
    }
  }

  /// The draft for [chatJid], or null when the box is empty.
  ///
  /// Kept in the database rather than in the text field's controller: the field
  /// dies with the page, and the whole point of a draft is that it survives
  /// leaving and coming back.
  Future<String?> draft(String chatJid) async {
    if (chatJid.trim().isEmpty) return null;
    await _awaitDraftHandoff(chatJid);
    final value = await metaValue('draft:$chatJid');
    return value == null || value.isEmpty ? null : value;
  }

  // A private draft is one atomic value in a separate slot. Older readers
  // must never restore its text alone into an ordinary room composer.
  // A leading slash cannot start a JID; a suffix could alias a full JID.
  String _privateDraftKey(String chat) => 'draft:/pm/$chat';

  Future<({String text, String? route})?> xmppDraft(String chat) async {
    if (chat.trim().isEmpty) return null;
    await _awaitDraftHandoff(chat);
    // Both slots must be read in the same snapshot, even if a submission or
    // a change of recipient finishes while the page is being reopened.
    final key = 'draft:$chat';
    final privateKey = _privateDraftKey(chat);
    final rows = await (select(
      meta,
    )..where((m) => m.key.isIn([key, privateKey]))).get();
    final text = rows.where((row) => row.key == key).firstOrNull?.value;
    final raw = rows.where((row) => row.key == privateKey).firstOrNull?.value;
    if (raw == null) return text == null ? null : (text: text, route: null);
    if (jsonDecode(raw) case [final String route, final String body]) {
      return (text: body, route: route);
    }
    throw const FormatException('Invalid private draft');
  }

  Future<void> setXmppDraft(String chat, String? text, {String? route}) =>
      transaction(() async {
        if (chat.trim().isEmpty) return;
        if (route != null && text != null && text.trim().isNotEmpty) {
          await setMetaValue(_privateDraftKey(chat), jsonEncode([route, text]));
          await setDraft(chat, null);
        } else {
          await deleteMetaValue(_privateDraftKey(chat));
          await setDraft(chat, text);
        }
      });

  Future<void> setDraft(String chatJid, String? text) {
    if (chatJid.trim().isEmpty) return Future.value();
    final key = 'draft:$chatJid';
    return text == null || text.trim().isEmpty
        ? deleteMetaValue(key)
        : setMetaValue(key, text);
  }

  /// A slow send must not erase text entered for the next message.
  Future<void> clearSentDraft(
    String chatJid,
    String sent, {
    String? route,
  }) async {
    final key = route == null ? 'draft:$chatJid' : _privateDraftKey(chatJid);
    final value = route == null ? sent : jsonEncode([route, sent]);
    await (delete(
      meta,
    )..where((m) => m.key.equals(key) & m.value.equals(value))).go();
  }

  /// A cancelled submission must never replace a newer draft.
  Future<void> restoreUnsentDraft(
    String chatJid,
    String text, {
    String? route,
  }) async {
    if (chatJid.trim().isEmpty || text.trim().isEmpty) return;
    final normal = 'draft:$chatJid';
    final private = _privateDraftKey(chatJid);
    await transaction(() async {
      // Insert-or-ignore protects the same slot. A newer draft addressed to a
      // different audience must also win over a late cancellation.
      if (await metaValue(route == null ? private : normal) != null) return;
      await into(meta).insert(
        MetaCompanion(
          key: Value(route == null ? normal : private),
          value: Value(route == null ? text : jsonEncode([route, text])),
        ),
        mode: InsertMode.insertOrIgnore,
      );
    });
  }

  /// Last group topic dismissed by this account.
  ///
  /// Compared to the live subject: equal → hide the floating banner; different
  /// (or missing) → show again until they open the detail and dismiss.
  Future<String?> readTopic(String chatJid) => metaValue('read_topic:$chatJid');

  Future<void> setReadTopic(String chatJid, String subject) async {
    final trimmed = subject.trim();
    if (trimmed.isEmpty) {
      await deleteMetaValue('read_topic:$chatJid');
      return;
    }
    await setMetaValue('read_topic:$chatJid', trimmed);
  }

  /// Pins a message, or unpins it when already pinned.
  Future<void> togglePinned(
    String chatJid,
    String stanzaId,
  ) => transaction(() async {
    if (chatJid.trim().isEmpty || stanzaId.trim().isEmpty) return;
    final removed = await unpin(chatJid, stanzaId);
    if (removed != 0) return;
    // A monotonic counter rather than the clock, for the reason on the column:
    // two pins inside one second must still have a defined order.
    // The expression is what gets read, not the column: with `max()` the result
    // set carries the aggregate, not a plain column.
    final highestExpr = pinnedMessages.sequence.max();
    final highest =
        await (selectOnly(pinnedMessages)
              ..addColumns([highestExpr])
              ..where(pinnedMessages.chatJid.equals(chatJid)))
            .getSingle();
    final next = (highest.read(highestExpr) ?? 0) + 1;
    await into(pinnedMessages).insert(
      PinnedMessagesCompanion.insert(
        chatJid: chatJid,
        stanzaId: stanzaId,
        sequence: Value(next),
      ),
    );
  });

  /// Idempotently pins or unpins a message, revalidating its exact local row.
  ///
  /// The pin table is keyed by event id, so a menu-time check can go stale:
  /// a peer can add a colliding id, or the row can be retracted, replaced or
  /// deleted while the menu is open. The write transaction checks again that
  /// [stanzaId] uniquely resolves to [rowId] in [chatJid] and that the row is
  /// not retracted. Returns true only when the stored pin state changed.
  /// Historical/ambiguous pins are removed explicitly through [unpin].
  Future<bool> setMessagePinned({
    required String chatJid,
    required int rowId,
    required String stanzaId,
    required bool pinned,
  }) => transaction(() async {
    if (chatJid.trim().isEmpty || stanzaId.trim().isEmpty || rowId <= 0) {
      return false;
    }
    final rows =
        await (select(messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.stanzaId.equals(stanzaId),
              )
              ..limit(2))
            .get();
    if (rows.length != 1) return false;
    final target = rows.single;
    if (target.id != rowId || target.retracted) return false;
    if (!pinned) return await unpin(chatJid, stanzaId) > 0;
    if (await isPinned(chatJid, stanzaId)) return false;
    final highestExpr = pinnedMessages.sequence.max();
    final highest =
        await (selectOnly(pinnedMessages)
              ..addColumns([highestExpr])
              ..where(pinnedMessages.chatJid.equals(chatJid)))
            .getSingle();
    final next = (highest.read(highestExpr) ?? 0) + 1;
    await into(pinnedMessages).insert(
      PinnedMessagesCompanion.insert(
        chatJid: chatJid,
        stanzaId: stanzaId,
        sequence: Value(next),
      ),
    );
    return true;
  });

  Future<bool> isPinned(String chatJid, String stanzaId) async =>
      (await (select(pinnedMessages)..where(
            (p) => p.chatJid.equals(chatJid) & p.stanzaId.equals(stanzaId),
          ))
          .getSingleOrNull()) !=
      null;

  /// Removing an already removed pin must never create it again.
  Future<int> unpin(String chatJid, String stanzaId) =>
      (delete(pinnedMessages)..where(
            (p) => p.chatJid.equals(chatJid) & p.stanzaId.equals(stanzaId),
          ))
          .go();

  /// Pinned messages in [chatJid], most recently pinned first.
  Stream<List<String>> watchPinned(String chatJid) =>
      (select(pinnedMessages)
            ..where((p) => p.chatJid.equals(chatJid))
            ..orderBy([
              (p) => OrderingTerm.desc(p.sequence),
              (p) => OrderingTerm.desc(p.pinnedAt),
              (p) => OrderingTerm.desc(p.stanzaId),
            ]))
          .watch()
          .map((rows) => rows.map((r) => r.stanzaId).toList());

  /// The JIDs currently blocked (XEP-0191).
  Future<Set<String>> blockedJids() async =>
      (await select(blockedContacts).get()).map((b) => b.jid).toSet();

  /// True when [jid] is blocked.
  Future<bool> isBlocked(String jid) async =>
      (await (select(
        blockedContacts,
      )..where((b) => b.jid.equals(jid))).getSingleOrNull()) !=
      null;

  /// Records that [jid] is blocked.
  ///
  /// Idempotent. The server pushes the whole block list on every change, so a
  /// duplicate entry is ordinary — and it arrives on the inbound path, where a
  /// thrown constraint violation would take the push handler down with it.
  Future<void> addBlocked(String jid) async {
    await into(blockedContacts).insert(
      BlockedContactsCompanion.insert(jid: jid),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// Records that [jid] is no longer blocked.
  Future<void> removeBlocked(String jid) async {
    await (delete(blockedContacts)..where((b) => b.jid.equals(jid))).go();
  }

  /// Commit the exact rendered boundary, badge and optional marker candidate
  /// together. A later arrival, even in the same second, is not part of this
  /// read. Manual inbox actions and other devices do not request a marker.
  Future<Message?> markChatRead(
    String chatJid, {
    DateTime? at,
    int? throughId,
    bool selectMarker = false,
  }) => transaction(() async {
    final chat = await getChat(chatJid);
    if (chat == null) return null;
    final previous = chat.lastReadAt.millisecondsSinceEpoch ~/ 1000;
    var seconds = (at ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    if (throughId != null) {
      final row = await messageById(throughId);
      if (row == null ||
          row.chatJid != chatJid ||
          row.timestamp.millisecondsSinceEpoch ~/ 1000 != seconds) {
        return null;
      }
    } else if (at == null) {
      // An explicit mark-all also covers a clock change or a future-dated import.
      seconds = seconds < previous ? previous : seconds;
      final latest = chat.lastActivity.millisecondsSinceEpoch ~/ 1000;
      if (seconds < latest) seconds = latest;
    }
    if (seconds < previous) return null;
    final id =
        throughId ??
        (await customSelect(
          'SELECT MAX(id) AS id FROM messages WHERE chat_jid=? AND timestamp=?',
          variables: [Variable(chatJid), Variable(seconds)],
        ).getSingle()).readNullable<int>('id') ??
        0;
    // Older databases only persisted seconds. Preserve the already-read
    // prefix of the tied arrivals, rather than resending its marker.
    final oldId =
        chat.lastReadId ??
        (await customSelect(
          'SELECT id FROM (SELECT id,timestamp FROM messages WHERE chat_jid=? '
          'AND incoming=1 AND silent_history=0 AND timestamp>=? '
          'ORDER BY timestamp DESC, id DESC LIMIT 1 OFFSET ?) WHERE timestamp=?',
          variables: [
            Variable(chatJid),
            Variable(previous),
            Variable(chat.unreadCount),
            Variable(previous),
          ],
        ).getSingleOrNull())?.read<int>('id') ??
        0;
    if (seconds == previous && id < oldId && throughId != null) return null;
    final end = seconds == previous && id < oldId ? oldId : id;
    final advanced = seconds > previous || end > oldId;
    if (!advanced && chat.unreadCount == 0) return null;
    Message? candidate;
    if (advanced && selectMarker && chat.unreadCount > 0) {
      // Choose the last newly read non-PM first. If it is unmarkable or
      // unaddressable the caller must not fall back to an older message.
      final route = chat.isGroup
          ? "(muc_route = ? OR (muc_route='' AND room_stanza_id!=''))"
          : "muc_route = ''";
      candidate = await customSelect(
        'SELECT * FROM messages WHERE chat_jid=? AND incoming=1 AND silent_history=0 '
        'AND (timestamp,id)>(?,?) AND (timestamp,id)<=(?,?) AND $route '
        'ORDER BY timestamp DESC, id DESC LIMIT 1',
        variables: [
          Variable(chatJid),
          Variable(previous),
          Variable(oldId),
          Variable(seconds),
          Variable(end),
          if (chat.isGroup) Variable(publicRoomRoute),
        ],
      ).map((row) => messages.map(row.data)).getSingleOrNull();
    }
    await customUpdate(
      'UPDATE chats SET last_read_at=?, last_read_id=?, '
      '(unread_count, unread_mentions) = ('
      ' SELECT MIN(unread_count, COUNT(*)), MIN(unread_mentions, COALESCE(SUM(mentions_me),0)) '
      ' FROM messages WHERE chat_jid=? AND incoming=1 AND silent_history=0 '
      ' AND (timestamp,id)>(?,?)) WHERE jid=?',
      variables: [
        Variable(seconds),
        Variable(end),
        Variable(chatJid),
        Variable(seconds),
        Variable(end),
        Variable(chatJid),
      ],
      updates: {chats},
    );
    return candidate;
  });

  /// Marks a conversation unread from the chat list (user action, not an
  /// arrival). Keeps an existing larger count; a read chat gets a 1 badge.
  Future<void> markChatManuallyUnread(String chatJid) async {
    await customUpdate(
      'UPDATE chats SET unread_count = CASE WHEN unread_count > 0 '
      'THEN unread_count ELSE 1 END WHERE jid = ?',
      variables: [Variable(chatJid)],
      updates: {chats},
    );
  }

  /// Count live arrivals atomically, including those in the read marker's
  /// second. Ignore older archive replays.
  Future<void> markChatUnread(
    String chatJid, {
    required DateTime arrivedAt,
    bool mentionsMe = false,
  }) async {
    // Raw SQL because drift's typed update cannot express
    // `unread_count = unread_count + 1`. The guard is in the same statement on
    // purpose: archive replay delivers old messages, and counting those would
    // show a badge for a conversation the user has already read.
    //
    // Seconds, not milliseconds: that is what drift stores a DateTime as, and
    // getting it wrong makes the comparison always false, so every replayed
    // message counts and the guard is quietly dead.
    final mentionBump = mentionsMe
        ? ', unread_mentions = unread_mentions + 1'
        : '';
    await customUpdate(
      'UPDATE chats SET unread_count = unread_count + 1$mentionBump '
      'WHERE jid = ? AND last_read_at <= ?',
      variables: [
        Variable(chatJid),
        Variable(arrivedAt.millisecondsSinceEpoch ~/ 1000),
      ],
      updates: {chats},
    );
  }

  /// Sets one of the per-conversation switches.
  Future<void> setChatFlag(
    String chatJid, {
    bool? pinned,
    bool? muted,
    bool? alwaysNotify,
    bool? archived,
  }) async {
    final updated = await (update(chats)..where((c) => c.jid.equals(chatJid)))
        .write(
          ChatsCompanion(
            pinned: pinned == null ? const Value.absent() : Value(pinned),
            muted: muted == null ? const Value.absent() : Value(muted),
            alwaysNotify: alwaysNotify == null
                ? const Value.absent()
                : Value(alwaysNotify),
            archived: archived == null ? const Value.absent() : Value(archived),
          ),
        );
    if (updated == 0) {
      // Pinning a conversation that has no row yet — opening a chat from a JID
      // and pinning it before any message exists. Creating the row keeps
      // "the flag is set" independent of "the conversation exists".
      await upsertChat(chatJid);
      await (update(chats)..where((c) => c.jid.equals(chatJid))).write(
        ChatsCompanion(
          pinned: pinned == null ? const Value.absent() : Value(pinned),
          muted: muted == null ? const Value.absent() : Value(muted),
          alwaysNotify: alwaysNotify == null
              ? const Value.absent()
              : Value(alwaysNotify),
          archived: archived == null ? const Value.absent() : Value(archived),
        ),
      );
    }
  }

  /// Conversations-style notification mode for [chatJid].
  Future<void> setChatNotifyMode(String chatJid, ChatNotifyMode mode) {
    final flags = mode.storageFlags;
    return setChatFlag(
      chatJid,
      muted: flags.muted,
      alwaysNotify: flags.alwaysNotify,
    );
  }

  /// Notification mode plus the Still notify list. The list is kept even
  /// when the mode is [ChatNotifyMode.all], so switching back does not
  /// drop the checks.
  Future<void> setChatNotifySettings(
    String chatJid, {
    required ChatNotifyMode mode,
    required List<String> except,
  }) async {
    await setChatNotifyMode(chatJid, mode);
    await (update(chats)..where((c) => c.jid.equals(chatJid))).write(
      ChatsCompanion(notifyExcept: Value(encodeNotifyExcept(except))),
    );
  }

  /// Messages in conversation order. `timestamp` first (so imported
  /// history sorts correctly), then `id` as the insertion-order
  /// tiebreaker for same-second messages.
  Stream<List<Message>> watchMessages(String chatJid) =>
      (select(messages)
            ..where((m) => m.chatJid.equals(chatJid))
            ..orderBy([
              (m) => OrderingTerm.asc(m.timestamp),
              (m) => OrderingTerm.asc(m.id),
            ]))
          .watch();

  /// Up to [limit] distinct non-empty threads in [chatJid], newest last-message first.
  ///
  /// Monocles `Conversation.recentThreads()` — used on contact / room profile.
  Future<List<RecentMessageThread>> recentMessageThreads(
    String chatJid, {
    int limit = 5,
  }) async {
    final rows =
        await (select(messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.threadId.equals('').not(),
              )
              ..orderBy([
                (m) => OrderingTerm.desc(m.timestamp),
                (m) => OrderingTerm.desc(m.id),
              ]))
            .get();
    final seen = <String>{};
    final out = <RecentMessageThread>[];
    for (final m in rows) {
      if (!seen.add(m.threadId)) continue;
      out.add(
        RecentMessageThread(
          threadId: m.threadId,
          threadParent: m.threadParent,
          preview: m.body,
          lastTime: m.timestamp,
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Makes [needle] safe to interpolate into a `LIKE` pattern.
  ///
  /// `%` and `_` are wildcards in SQL, so a user typing them gets matches that
  /// have nothing to do with what they asked for — `%%%` in particular is true
  /// of every row, which turns "I typed three percent signs" into "here is
  /// your entire history". `escape` tells SQLite to treat `\` as the escape
  /// character, so the wildcards become literal.
  ///
  /// Also collapses a needle that is nothing but wildcards to a string that
  /// cannot match, because `ESCAPE` alone leaves `%%%` matching everything.
  static String _likePattern(String needle) {
    final escaped = needle
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    if (escaped.replaceAll(RegExp(r'\\'), '').trim().isEmpty) {
      // Only wildcards (or nothing). There is no honest result for this query.
      return '\\x00';
    }
    return '%$escaped%';
  }

  /// Messages whose body contains [needle], newest first.
  ///
  /// Case-insensitive, because a user typing "ok" is looking for "OK" too, and
  /// because making them reach for a capitals toggle to find their own message
  /// is the kind of friction that gets reported as "search is broken".
  ///
  /// Excludes two kinds of row, because a result the user cannot act on is
  /// worse than a missing result:
  ///   * messages we could not open — their body is a placeholder, and matching
  ///     the placeholder text would send them looking for words nobody wrote;
  ///   * retracted messages — the body is kept on purpose so the sender can
  ///     still read what they said, and a user who deleted it does not expect
  ///     to find it again in search.
  ///
  /// Only ever consulted from a search, never on the message-list path: a `LIKE`
  /// scan per keystroke over a table that grows with the archive is fine, but
  /// running it for every conversation in the chat list is not.
  Stream<List<Message>> searchMessages(
    String needle, {
    int limit = 200,
    String? chatJid,
    bool filtered = false,
    DateTime? start,
    DateTime? end,
  }) {
    final text = needle.trim();
    if (text.isEmpty && !filtered) return Stream.value(const []);
    final query = select(messages)
      ..where(
        (m) =>
            m.chatJid.isNotInQuery(_requestJids()) &
            m.retracted.equals(false) &
            m.encMode.isNotIn(EncModeToken.failureWires),
      )
      ..orderBy([
        (m) => OrderingTerm.desc(m.timestamp),
        (m) => OrderingTerm.desc(m.id),
      ]);
    if (chatJid != null) query.where((m) => m.chatJid.equals(chatJid));
    if (start != null) {
      query.where((m) => m.timestamp.isBiggerOrEqualValue(start));
    }
    if (end != null) query.where((m) => m.timestamp.isSmallerThanValue(end));
    if (text.isNotEmpty) {
      query.where((m) => m.body.like(_likePattern(text), escapeChar: r'\'));
    }
    if (!filtered) query.limit(limit);
    return query.watch();
  }

  /// Creates or updates a chat row.
  ///
  /// New rows get [at], or [chatActivityEpoch] when omitted (no messages yet).
  /// On conflict, [lastActivity] is left alone unless [at] is passed — roster
  /// sync must not rewrite every contact's time to "now".
  ///
  /// [isGroup] / [mucNick] / [mucPrivateNonAnonymous] are optional so a later
  /// 1:1 upsert cannot wipe a room's MODE_MULTI flags.
  Future<void> upsertChat(
    String jid, {
    String? title,
    DateTime? at,
    bool? isGroup,
    String? mucNick,
    bool? mucPrivateNonAnonymous,
  }) async {
    final row = ChatsCompanion(
      jid: Value(jid),
      // New rows need a title; omit [title] and we seed with the address.
      title: Value(title ?? jid),
      lastActivity: Value(at ?? chatActivityEpoch),
      isGroup: isGroup != null ? Value(isGroup) : const Value.absent(),
      mucNick: mucNick != null ? Value(mucNick) : const Value.absent(),
      mucPrivateNonAnonymous: mucPrivateNonAnonymous != null
          ? Value(mucPrivateNonAnonymous)
          : const Value.absent(),
    );
    // Drift cannot emit `DO UPDATE SET` with zero columns. When the caller
    // only ensures the row exists, insert-or-ignore leaves an existing title /
    // nick / flags alone.
    final hasConflictUpdate =
        title != null ||
        at != null ||
        isGroup != null ||
        mucNick != null ||
        mucPrivateNonAnonymous != null;
    if (!hasConflictUpdate) {
      await into(chats).insert(row, mode: InsertMode.insertOrIgnore);
      return;
    }
    await into(chats).insert(
      row,
      onConflict: DoUpdate(
        (_) => ChatsCompanion(
          // Never clobber a bookmark/disco name just because a message arrived
          // without an explicit title.
          title: title != null ? Value(title) : const Value.absent(),
          lastActivity: at != null ? Value(at) : const Value.absent(),
          isGroup: isGroup != null ? Value(isGroup) : const Value.absent(),
          mucNick: mucNick != null ? Value(mucNick) : const Value.absent(),
          mucPrivateNonAnonymous: mucPrivateNonAnonymous != null
              ? Value(mucPrivateNonAnonymous)
              : const Value.absent(),
        ),
      ),
    );
  }

  /// One conversation row, or null.
  Future<Chat?> getChat(String jid) =>
      (select(chats)..where((c) => c.jid.equals(jid))).getSingleOrNull();

  /// Claim the leave once, even when a local action races its server echo.
  Future<bool> clearRoomNick(String jid, {String? expectedNick}) async =>
      await (update(chats)..where(
            (c) =>
                c.jid.equals(jid) &
                c.isGroup.equals(true) &
                (expectedNick == null
                    ? c.mucNick.equals('').not()
                    : c.mucNick.equals(expectedNick)),
          ))
          .write(const ChatsCompanion(mucNick: Value(''))) >
      0;

  /// A delayed disco response cannot recreate a deleted chat or update a
  /// room we have already left.
  Future<void> updateRoomEncryption(String jid, String nick, bool enabled) =>
      (update(chats)..where(
            (c) =>
                c.jid.equals(jid) &
                c.isGroup.equals(true) &
                c.mucNick.equals(nick) &
                c.mucPrivateNonAnonymous.equals(enabled).not(),
          ))
          .write(ChatsCompanion(mucPrivateNonAnonymous: Value(enabled)));

  /// Only replace a placeholder, even if a bookmark was renamed during disco.
  Future<bool> fillRoomTitle(String jid, String nick, String name) async =>
      await (update(chats)..where(
            (c) =>
                c.jid.equals(jid) &
                c.isGroup.equals(true) &
                c.mucNick.equals(nick) &
                c.title.isIn(['', jid, jid.split('@').first]) &
                c.title.equals(name).not(),
          ))
          .write(ChatsCompanion(title: Value(name))) >
      0;

  /// A bookmark can supply the nick before discovery supplies the policy.
  Stream<({String nick, bool encryptable})> watchRoomAccess(String jid) =>
      (selectOnly(chats)
            ..addColumns([chats.mucNick, chats.mucPrivateNonAnonymous])
            ..where(chats.jid.equals(jid)))
          .watchSingleOrNull()
          .map(
            (row) => (
              nick: row?.read(chats.mucNick) ?? '',
              encryptable: row?.read(chats.mucPrivateNonAnonymous) ?? false,
            ),
          )
          .distinct();

  /// Rooms with a nick to rejoin after login (Conversations connectMultiMode).
  Future<List<Chat>> groupChatsForJoin() => (select(
    chats,
  )..where((c) => c.isGroup.equals(true) & c.mucNick.equals('').not())).get();

  /// Inserts one message row (no pending-correction merge).
  Future<int> insertMessageRow(MessagesCompanion message) =>
      into(messages).insert(message);

  /// Bumps [chatJid] lastActivity when [ts] is newer.
  Future<void> bumpChatActivityIfNewer(String chatJid, DateTime ts) {
    return (update(chats)..where(
          (c) => c.jid.equals(chatJid) & c.lastActivity.isSmallerThanValue(ts),
        ))
        .write(ChatsCompanion(lastActivity: Value(ts)));
  }

  /// Run inside the caller's transaction. Only unlink the returned private
  /// files after commit, and only when no surviving message uses the path.
  Future<MessageDeletion> _removeMessages(Expression<bool> filter) async {
    final path = messages.localPath;
    final retained = selectOnly(messages)
      ..addColumns([path])
      ..where(filter.not() & path.equals('').not());
    final paths =
        await (selectOnly(messages, distinct: true)
              ..addColumns([path])
              ..where(
                filter & path.equals('').not() & path.isNotInQuery(retained),
              ))
            .map((row) => row.read(path)!)
            .get();
    final count = await (delete(messages)..where((_) => filter)).go();
    return (count: count, paths: paths);
  }

  Future<void> _deleteRelated(
    Expression<bool> Function(Expression<String>, Expression<String>) matches,
  ) async {
    await (delete(
      pinnedMessages,
    )..where((r) => matches(r.chatJid, r.stanzaId))).go();
    await (delete(
      messageTranslations,
    )..where((r) => matches(r.chatJid, r.stanzaId))).go();
    await (delete(
      reactions,
    )..where((r) => matches(r.chatJid, r.targetId))).go();
    await (delete(
      peerTransCandidates,
    )..where((r) => matches(r.chatJid, r.parentId))).go();
    await (delete(
      pendingPeerTrans,
    )..where((r) => matches(r.chatJid, r.parentId))).go();
  }

  Future<MessageDeletion> _deleteHistory(String chatJid) async {
    await deleteMetaValue('calls:$chatJid');
    await deleteMetaValue('$_activityPrefix$chatJid');
    await deleteMetaValue(mamOlderExhaustedKey(chatJid));
    await clearOutbox(chatJid);
    await (delete(
      pendingCorrections,
    )..where((r) => r.chatJid.equals(chatJid))).go();
    await _deleteRelated((jid, _) => jid.equals(chatJid));
    return _removeMessages(messages.chatJid.equals(chatJid));
  }

  /// Drops a chat row and its messages/pins (after room destroy / leave wipe).
  Future<MessageDeletion> deleteChat(String chatJid) {
    return transaction(() async {
      await deleteMetaValue('request:$chatJid');
      await clearRoomDestroyed(chatJid);
      await deleteMetaValue('trusted:$chatJid');
      await deleteMetaValue('read_topic:$chatJid');
      final result = await _deleteHistory(chatJid);
      await (delete(
        chatTranslateSettings,
      )..where((s) => s.chatJid.equals(chatJid))).go();
      await (delete(chats)..where((c) => c.jid.equals(chatJid))).go();
      await deleteMetaValue('draft:$chatJid');
      await deleteMetaValue(_privateDraftKey(chatJid));
      await deleteMetaValue('plaintext_ack:$chatJid');
      await deleteMetaValue(roomMembersKey(chatJid));
      await forgetAvatar(chatJid);
      await saveRoomDescription(chatJid, '');
      return result;
    });
  }

  /// Removes every stored message of one conversation from this device.
  ///
  /// The server is untouched: the other side keeps its copy, and archived
  /// messages will come back on the next MAM fetch. That distinction is why
  /// the UI words this as "clear history on this device".
  Future<MessageDeletion> clearChatMessages(String chatJid) {
    return transaction(() async {
      final result = await _deleteHistory(chatJid);
      await (update(chats)..where((c) => c.jid.equals(chatJid))).write(
        ChatsCompanion(lastActivity: Value(chatActivityEpoch)),
      );
      return result;
    });
  }

  /// Deletes messages with `timestamp < cutoff` (Conversations expiry).
  ///
  /// Use subqueries so large histories never exceed SQLite's parameter limit.
  Future<MessageDeletion> expireMessagesOlderThan(DateTime cutoff) {
    return transaction(() async {
      await (delete(
        pendingCorrections,
      )..where((r) => r.correctedAt.isSmallerThanValue(cutoff))).go();
      for (final row in await metaEntriesWithPrefix(_activityPrefix)) {
        final entries = _activities(row.value);
        if (entries.isEmpty || entries.first.at.isBefore(cutoff)) {
          entries.removeWhere((e) => e.at.isBefore(cutoff));
          await _saveActivities(row.key, entries);
        }
      }
      final expired = messages.timestamp.isSmallerThanValue(cutoff);
      final chats =
          await (selectOnly(messages, distinct: true)
                ..addColumns([messages.chatJid])
                ..where(expired))
              .get();
      for (final row in chats) {
        final chat = row.read(messages.chatJid)!;
        final inChat = expired & messages.chatJid.equals(chat);
        final ids = selectOnly(messages)
          ..addColumns([messages.stanzaId])
          ..where(inChat & messages.stanzaId.equals('').not());
        final roomIds = selectOnly(messages)
          ..addColumns([messages.roomStanzaId])
          ..where(inChat & messages.roomStanzaId.equals('').not());
        Expression<bool> matches(
          Expression<String> jid,
          Expression<String> id,
        ) => jid.equals(chat) & (id.isInQuery(ids) | id.isInQuery(roomIds));
        await _deleteRelated(matches);
      }
      return _removeMessages(expired);
    });
  }

  /// Records the local cache path after a successful download.
  Future<int> setMessageLocalPath(int messageId, String path) {
    return (update(messages)..where((m) => m.id.equals(messageId))).write(
      MessagesCompanion(localPath: Value(path)),
    );
  }

  // Rows without a protocol ID must never match one another.
  Expression<bool> _outgoingStanza(String chat, String id) => id.isEmpty
      ? const Constant(false)
      : messages.chatJid.equals(chat) &
            messages.stanzaId.equals(id) &
            messages.incoming.equals(false);

  /// Delivery receipts and MUC reflections share the send status transition.
  Future<int> markDelivered(String chatJid, String stanzaId) =>
      updateSendStatus(chatJid, stanzaId, MessageSendStatus.sendReceived);

  /// Updates [sendStatus] for one outgoing stanza id.
  ///
  /// The transition table is deliberately narrow: "handed to stream" is only
  /// reachable from "waiting", and late socket/ack results cannot overwrite a
  /// rejection or receipt. A receipt may still promote an unconfirmed or
  /// failed row because it is positive evidence that the peer saw the message.
  Future<int> updateSendStatus(
    String chatJid,
    String stanzaId,
    int status, {
    String deliveryError = '',
  }) {
    final failed = status == MessageSendStatus.sendFailed;
    return (update(messages)..where((m) {
          final outgoing = _outgoingStanza(chatJid, stanzaId);
          // Socket completion, error stanzas and receipts may arrive in any order.
          return switch (status) {
            MessageSendStatus.waiting || MessageSendStatus.unsend =>
              outgoing & m.sendStatus.equals(MessageSendStatus.waiting),
            MessageSendStatus.send || MessageSendStatus.sendFailed =>
              outgoing &
                  m.sendStatus.isIn([
                    MessageSendStatus.waiting,
                    MessageSendStatus.unsend,
                    MessageSendStatus.send,
                  ]),
            MessageSendStatus.sendReceived =>
              outgoing &
                  m.sendStatus.isIn([
                    MessageSendStatus.waiting,
                    MessageSendStatus.unsend,
                    MessageSendStatus.send,
                    MessageSendStatus.sendReceived,
                    MessageSendStatus.sendFailed,
                  ]),
            _ => outgoing,
          };
        }))
        .write(
          MessagesCompanion(
            sendStatus: Value(status),
            deliveryError: Value(failed ? deliveryError : ''),
          ),
        );
  }

  /// Called once before an XMPP account starts sending. Its previous
  /// in-memory transport queue cannot survive a process restart, so locally
  /// queued (`waiting`) and handed-but-unconfirmed (`unsend`) rows both become
  /// visible failures. Row-backed sends resume through explicit retry, which
  /// can revalidate consent, route and payload; only Outbox entries with no
  /// local row auto-replay.
  Future<int> failInterruptedSends() =>
      (update(messages)..where(
            (m) =>
                m.incoming.equals(false) &
                m.sendStatus.isIn([
                  MessageSendStatus.waiting,
                  MessageSendStatus.unsend,
                ]),
          ))
          .write(
            const MessagesCompanion(
              sendStatus: Value(MessageSendStatus.sendFailed),
            ),
          );

  /// Corrects the declared track of an outgoing row.
  ///
  /// The row is written as soon as the send is queued — before the track is
  /// resolved, so the bubble is not held up by the peer's PEP round-trips —
  /// and the resolution can substitute a different track. Without this the
  /// badge would keep showing the track the composer was set to rather than
  /// the one the message actually went out on.
  Future<int> updateEncMode(String chatJid, String stanzaId, String encMode) =>
      (update(messages)..where((m) => _outgoingStanza(chatJid, stanzaId)))
          .write(MessagesCompanion(encMode: Value(encMode)));

  /// Replaces the body of an outgoing row that has not left yet.
  ///
  /// Used when encrypted auto-translate substitutes the translation for the
  /// text the user typed, so the bubble matches the stanza. The original
  /// stays in [messageTranslations] and is not sent.
  Future<int> updateOutgoingBody(
    String chatJid,
    String stanzaId,
    String body,
  ) => (update(messages)..where((m) => _outgoingStanza(chatJid, stanzaId)))
      .write(MessagesCompanion(body: Value(body)));

  /// Fills in the share URL once an HTTP upload that already has a bubble
  /// finishes. The row is inserted first so the file can show upload progress.
  Future<int> updateOutgoingFileUrl(
    String chatJid,
    String stanzaId, {
    required String body,
    required String mediaUrl,
  }) => (update(messages)..where((m) => _outgoingStanza(chatJid, stanzaId)))
      .write(MessagesCompanion(body: Value(body), mediaUrl: Value(mediaUrl)));

  /// Completes the metadata of an outgoing sticker after its upload is ready.
  /// The local row is inserted first so its cached image can render while that
  /// upload is in flight.
  Future<int> updateOutgoingSticker(
    String chatJid,
    String stanzaId, {
    required String body,
    required String mediaUrl,
    required String mediaMime,
    required String mediaName,
  }) => (update(messages)..where((m) => _outgoingStanza(chatJid, stanzaId)))
      .write(
        MessagesCompanion(
          body: Value(body),
          mediaUrl: Value(mediaUrl),
          mediaMime: Value(mediaMime),
          mediaName: Value(mediaName),
        ),
      );

  Future<MessageDeletion> discardFailed(int id, String chat) =>
      transaction(() async {
        final failed =
            messages.id.equals(id) &
            messages.chatJid.equals(chat) &
            messages.incoming.equals(false) &
            messages.sendStatus.equals(MessageSendStatus.sendFailed);
        final row = await (select(
          messages,
        )..where((m) => failed)).getSingleOrNull();
        if (row != null && row.stanzaId.isNotEmpty) {
          await _removeOutboxEntry(chat, row.stanzaId);
        }
        return _removeMessages(failed);
      });

  /// Removes a queued outgoing row that was never sent.
  ///
  /// Used when the user cancels at a track dialog: the row existed only so the
  /// bubble could appear immediately, and a send the user chose not to make
  /// must leave no trace rather than a permanent "failed" mark.
  Future<int> deleteOutgoingByStanzaId(String chatJid, String stanzaId) =>
      (delete(messages)..where((m) => _outgoingStanza(chatJid, stanzaId))).go();

  /// Only the contiguous run of delivered messages immediately before the
  /// target can be upgraded. A tie is not evidence of a strictly earlier send.
  Future<int> markDisplayed(
    String chatJid,
    String stanzaId,
  ) => transaction(() async {
    final target = await _uniqueMessage(
      chatJid,
      _outgoingStanza(chatJid, stanzaId) & messages.mucRoute.equals(''),
    );
    if (target == null) return 0;
    final sec = target.timestamp.millisecondsSinceEpoch ~/ 1000;
    final barrier = await customSelect(
      'SELECT timestamp,id FROM messages WHERE chat_jid=? AND (timestamp,id)<(?,?) '
      "AND (timestamp=? OR incoming=1 OR muc_route!='' OR send_status!=?) "
      'ORDER BY timestamp DESC, id DESC LIMIT 1',
      variables: [
        Variable(chatJid),
        Variable(sec),
        Variable(target.id),
        Variable(sec),
        const Variable(MessageSendStatus.sendReceived),
      ],
    ).getSingleOrNull();
    return customUpdate(
      "UPDATE messages SET send_status=?, delivery_error='' WHERE chat_jid=? "
      'AND (timestamp,id)<=(?,?) ${barrier == null ? '' : 'AND (timestamp,id)>(?,?)'}',
      variables: [
        const Variable(MessageSendStatus.sendDisplayed),
        Variable(chatJid),
        Variable(sec),
        Variable(target.id),
        if (barrier != null) ...[
          Variable(barrier.read<int>('timestamp')),
          Variable(barrier.read<int>('id')),
        ],
      ],
      updates: {messages},
    );
  });

  Future<Message?> receivedMarkerTarget(String chat, String id) async {
    final row = await _uniqueMessage(
      chat,
      messages.stanzaId.equals(id) &
          messages.incoming.equals(true) &
          messages.mucRoute.equals(''),
    );
    return row?.sender.split('/').first == chat ? row : null;
  }

  /// Unique outgoing row addressed by [id], for delivery/display ownership.
  Future<Message?> outgoingMarkerTarget(String chat, String id) =>
      _uniqueMessage(chat, _outgoingStanza(chat, id));

  /// A sender-chosen id is meaningful only together with the original author.
  /// In particular an unknown server id must never fall back to a PM or origin.
  Future<Message?> groupMarkerTarget(
    String chat,
    String id, {
    String? author,
  }) async {
    if (id.isEmpty) return null;
    final row = author == null
        ? await messageWithRoomId(chat, id)
        : await _uniqueMessage(
            chat,
            messages.stanzaId.equals(id) &
                messages.sender.equals(author) &
                messages.incoming.equals(author != 'me') &
                messages.mucRoute.equals(publicRoomRoute),
          );
    if (row == null || !row.publicRoomMessage) return null;
    if (row.incoming
        ? row.sender.split('/').first != chat
        : row.sender != 'me') {
      return null;
    }
    return row;
  }

  /// A group receipt records one member on the addressed message. Only a
  /// complete live audience can advance the permanent delivery status.
  Future<void> noteGroupRead({
    required Message target,
    required String readerJid,
    required Set<String>? audience,
  }) => transaction(() async {
    final reader = readerJid.trim().toLowerCase();
    if (reader.isEmpty) return;
    final row = await messageById(target.id);
    if (row == null ||
        !row.publicRoomMessage ||
        row.chatJid != target.chatJid) {
      return;
    }
    final readers = decodeReadBy(row.readBy);
    final changed = readers.add(reader);
    final displayed =
        !row.incoming &&
        audience != null &&
        audience.isNotEmpty &&
        readers.containsAll(audience) &&
        (row.sendStatus == MessageSendStatus.send ||
            row.sendStatus == MessageSendStatus.sendReceived);
    if (!changed && !displayed) return;
    await (update(messages)..where((m) => m.id.equals(row.id))).write(
      MessagesCompanion(
        readBy: Value(encodeReadBy(readers)),
        sendStatus: displayed
            ? const Value(MessageSendStatus.sendDisplayed)
            : const Value.absent(),
      ),
    );
  });

  /// Own RFC 6121 `<show/>` preference (`online` / `chat` / `away` / `xa` / `dnd`).
  Future<String> ownPresenceShowWire() async =>
      (await metaValue('pref_presence_show')) ?? 'chat';

  Future<void> setOwnPresenceShowWire(String show) =>
      setMetaValue('pref_presence_show', show);

  Stream<MessagePreview?> watchLastMessage(String chatJid) {
    final query = select(messages)
      ..where((m) => m.chatJid.equals(chatJid))
      ..orderBy([
        (m) => OrderingTerm.desc(m.timestamp),
        (m) => OrderingTerm.desc(m.id),
      ])
      ..limit(1);
    return query
        .watchSingleOrNull()
        .map(
          (row) => row == null
              ? null
              : messagePreview(
                  body: row.body,
                  own: !row.incoming,
                  senderName: occupantNick(row.sender) ?? '',
                  mediaUrl: row.mediaUrl,
                  mediaMime: row.mediaMime,
                  mediaName: row.mediaName,
                  decryptionFailed: EncModeToken.failureWires.contains(
                    row.encMode,
                  ),
                  retracted: row.retracted,
                ),
        )
        .distinct();
  }

  /// The stored row addressed by [stanzaId], or null.
  Future<Message?> messageWithStanzaId(String chatJid, String stanzaId) async {
    if (stanzaId.isEmpty) return null;
    return _uniqueMessage(chatJid, messages.stanzaId.equals(stanzaId));
  }

  Future<Message?> messageById(int id) =>
      (select(messages)..where((m) => m.id.equals(id))).getSingleOrNull();

  /// Parent lookup for peertrans: origin-id / message id, then room stanza-id.
  Future<Message?> messageAddressedInChat(String chatJid, String id) async {
    if (id.isEmpty) return null;
    final byStanza = await messageWithStanzaId(chatJid, id);
    if (byStanza != null) return byStanza;
    return messageWithRoomId(chatJid, id);
  }

  Future<Message?> messageWithRoomId(String chatJid, String id) async {
    if (id.isEmpty) return null;
    return _uniqueMessage(chatJid, messages.roomStanzaId.equals(id));
  }

  // Imported histories may reuse the same origin ID for different senders.
  // An ambiguous reference cannot safely select a message to edit or retract.
  Future<Message?> _uniqueMessage(String chat, Expression<bool> match) async {
    final rows =
        await (select(messages)
              ..where((m) => m.chatJid.equals(chat) & match)
              ..limit(2))
            .get();
    return rows.length == 1 ? rows.single : null;
  }

  /// When true, only MUC owner/admin peertrans is merged.
  Future<bool> peertransAdminsOnly() async =>
      (await metaValue(prefPeertransAdminsOnlyKey)) == '1';

  Future<void> setPeertransAdminsOnly(bool enabled) =>
      setMetaValue(prefPeertransAdminsOnlyKey, enabled ? '1' : '0');

  /// Fills the room's stanza-id on a message we already stored.
  ///
  /// Conversations `markMessage` / duplicate handling only writes `serverMsgId`
  /// when the row does not have one yet. A later copy must not replace it.
  Future<void> setRoomStanzaId(
    String chatJid,
    String stanzaId,
    String roomStanzaId, {
    String? sender,
  }) async {
    if (stanzaId.isEmpty || roomStanzaId.isEmpty) return;
    await (update(messages)..where(
          (m) =>
              m.chatJid.equals(chatJid) &
              m.stanzaId.equals(stanzaId) &
              m.mucRoute.equals(publicRoomRoute) &
              (sender == null
                  ? const Constant(true)
                  : m.sender.equals(sender)) &
              m.roomStanzaId.equals(''),
        ))
        .write(MessagesCompanion(roomStanzaId: Value(roomStanzaId)));
  }

  /// Finds an already-stored inbound message by its stanza id, so that a
  /// second copy (e.g. carbon + direct delivery) is not duplicated.
  Future<int?> findByStanzaId(String chatJid, String stanzaId) async {
    if (stanzaId.isEmpty) return null;
    final row =
        await (select(messages)
              ..where(
                (m) => m.chatJid.equals(chatJid) & m.stanzaId.equals(stanzaId),
              )
              ..limit(1))
            .getSingleOrNull();
    return row?.id;
  }

  Future<void> _createDefaultStickerAlbum() => into(stickerAlbums).insert(
    StickerAlbumsCompanion.insert(
      id: Value(defaultStickerAlbumId),
      name: defaultStickerAlbum.name,
    ),
  );

  Selectable<StickerAlbum> stickerAlbumsQuery() =>
      select(stickerAlbums)..orderBy([(c) => OrderingTerm.asc(c.id)]);

  Future<int?> saveStickerAlbum(String name, {int? id}) => transaction(
    () async {
      final label = name.trim();
      if (label.isEmpty || id == defaultStickerAlbumId) return null;
      final existing = await (select(
        stickerAlbums,
      )..where((p) => p.name.equals(label))).getSingleOrNull();
      if (existing != null) return existing.id == id ? id : null;
      if (id == null) {
        return into(stickerAlbums)
            .insert(StickerAlbumsCompanion.insert(name: label));
      }
      final count = await (update(stickerAlbums)..where((p) => p.id.equals(id)))
          .write(StickerAlbumsCompanion(name: Value(label)));
      return count == 1 ? id : null;
    },
  );

  Future<void> deleteStickerAlbum(int id) => transaction(() async {
    if (id == defaultStickerAlbumId) return;
    final removed = await (delete(
      stickerAlbumMembers,
    )..where((m) => m.albumId.equals(id))).goAndReturn();
    await (delete(stickerAlbums)..where((c) => c.id.equals(id))).go();
    for (final entry in removed) {
      await _forgetUnusedResource(entry.resourceId);
    }
  });

  Selectable<StickerResource> _albumStickers(int albumId) =>
      (select(stickerResources).join([
              innerJoin(
                stickerAlbumMembers,
                stickerAlbumMembers.resourceId.equalsExp(stickerResources.id),
                useColumns: false,
              ),
            ])
            ..where(stickerAlbumMembers.albumId.equals(albumId))
            ..orderBy([
              OrderingTerm.asc(stickerAlbumMembers.position),
              OrderingTerm.asc(stickerResources.id),
            ]))
          .map((row) => row.readTable(stickerResources));

  Stream<List<StickerResource>> watchAlbumStickers([
    int albumId = defaultStickerAlbumId,
  ]) => _albumStickers(albumId).watch();
  Future<List<StickerResource>> albumStickers([
    int albumId = defaultStickerAlbumId,
  ]) => _albumStickers(albumId).get();

  /// Never include items added after the user confirmed publication.
  Future<List<StickerResource>> confirmedAlbumStickers(
    int albumId,
    Set<int> resourceIds,
  ) async =>
      (await albumStickers(albumId))
          .where((row) => resourceIds.contains(row.id))
          .toList();

  Future<Set<int>> albumResourceIds(int albumId) async => {
    for (final row in await (select(
      stickerAlbumMembers,
    )..where((m) => m.albumId.equals(albumId))).get())
      row.resourceId,
  };

  Future<Set<int>> stickerAlbumIds(int resourceId) async => {
    for (final row in await (select(
      stickerAlbumMembers,
    )..where((m) => m.resourceId.equals(resourceId))).get())
      row.albumId,
  };

  Future<StickerResource?> stickerByHash(String hash) => (select(
    stickerResources,
  )..where((s) => s.contentHash.equals(hash))).getSingleOrNull();

  Future<StickerResource?> stickerById(int id) => (select(
    stickerResources,
  )..where((s) => s.id.equals(id))).getSingleOrNull();

  Future<StickerResource> outgoingStickerResource(
    OutgoingSticker selection,
  ) async {
    final id = selection.resourceId;
    if (id != null) {
      final saved = await stickerById(id);
      if (saved != null) return saved;
    }
    // Offline sends keep their bytes even if the favorite was removed.
    return stickerResource(selection.bytes, stickerMimeType(selection.bytes));
  }

  Future<StickerResource> stickerResource(Uint8List bytes, String mime) async {
    final hash = await stickerContentHash(bytes);
    return transaction(() async {
      final existing = await stickerByHash(hash);
      if (existing != null) return existing;
      return into(stickerResources).insertReturning(
        StickerResourcesCompanion.insert(
          image: bytes,
          mime: mime,
          contentHash: hash,
        ),
      );
    });
  }

  Future<StickerSaveResult> addSticker({
    required Uint8List image,
    required String mime,
    Set<int> albumIds = const {defaultStickerAlbumId},
  }) => transaction(() async {
    if (albumIds.isEmpty) throw ArgumentError.value(albumIds);
    final resource = await stickerResource(image, mime);
    final existing = await stickerAlbumIds(resource.id);
    await _addToAlbums(resource.id, albumIds);
    return StickerSaveResult(
      resourceId: resource.id,
      alreadySaved: existing.containsAll(albumIds),
    );
  });

  Future<void> _addToAlbums(int id, Set<int> add) async {
    final rows = await (select(
      stickerAlbums,
    )..where((p) => p.id.isIn(add))).get();
    if (rows.length != add.length) {
      throw StateError('Sticker album removed');
    }
    for (final albumId in add) {
      final max = stickerAlbumMembers.position.max();
      final row =
          await (selectOnly(stickerAlbumMembers)
                ..addColumns([max])
                ..where(stickerAlbumMembers.albumId.equals(albumId)))
              .getSingle();
      await into(stickerAlbumMembers).insertOnConflictUpdate(
        StickerAlbumMember(
          albumId: albumId,
          resourceId: id,
          position: (row.read(max) ?? 0) + 1,
        ),
      );
    }
  }

  Future<bool> _hasStickerResource(int id) async =>
      await (selectOnly(stickerResources)
            ..addColumns([stickerResources.id])
            ..where(stickerResources.id.equals(id)))
          .getSingleOrNull() !=
      null;

  /// Apply only the changes made in the picker. Unrelated albums remain intact.
  Future<void> updateStickerMemberships(
    int id, {
    Set<int> add = const {},
    Set<int> remove = const {},
  }) => transaction(() async {
    if (add.isNotEmpty) {
      if (!await _hasStickerResource(id)) throw StateError('Sticker removed');
      await _addToAlbums(id, add);
    }
    if (remove.isNotEmpty) {
      await (delete(
        stickerAlbumMembers,
      )..where((m) => m.resourceId.equals(id) & m.albumId.isIn(remove))).go();
      await _forgetUnusedResource(id);
    }
  });

  Future<StickerUpload?> stickerLink({
    required int id,
    required StickerSendKind kind,
    required bool asImage,
    String scope = '',
  }) async {
    final rows =
        await (select(stickerUploads)
              ..where(
                (u) =>
                    u.resourceId.equals(id) &
                    u.transport.equals(kind.name) &
                    u.scope.equals(scope),
              )
              ..orderBy([(u) => OrderingTerm.desc(u.asImage.equals(asImage))]))
            .get();
    final now = DateTime.now();
    for (final row in rows) {
      if (stickerLinkUsable(
        url: row.url,
        uploadedAt: row.uploadedAt,
        kind: kind,
        now: now,
      )) {
        return row;
      }
    }
    return null;
  }

  Future<void> rememberStickerLink({
    required int id,
    required StickerSendKind kind,
    required bool asImage,
    required String url,
    required DateTime uploadedAt,
    String scope = '',
    String? fileInfo,
  }) => transaction(() async {
    // The user may have removed the file during the network request.
    if (!await _hasStickerResource(id)) return;
    await into(stickerUploads).insertOnConflictUpdate(
      StickerUploadsCompanion.insert(
        resourceId: id,
        transport: kind.name,
        asImage: asImage,
        scope: scope,
        url: url,
        uploadedAt: uploadedAt,
        fileInfo: Value(fileInfo),
      ),
    );
  });

  Future<void> _forgetUnusedResource(int id) async {
    await (delete(stickerResources)..where(
          (s) =>
              s.id.equals(id) &
              s.id.isNotInQuery(
                selectOnly(stickerAlbumMembers)
                  ..addColumns([stickerAlbumMembers.resourceId]),
              ) &
              s.id.isNotInQuery(
                selectOnly(stickerAliases)
                  ..addColumns([stickerAliases.resourceId]),
              ),
        ))
        .go();
  }

  static const _stickerPacksMetaKey = 'sticker_packs';

  /// Locally remembered XEP-0449 packs, in display order.
  Stream<List<StickerPackRecord>> watchStickerPackRecords() =>
      (select(meta)..where((m) => m.key.equals(_stickerPacksMetaKey)))
          .watchSingleOrNull()
          .map((row) => StickerPackRecord.decodeList(row?.value));

  Future<List<StickerPackRecord>> stickerPackRecords() async {
    final raw = await metaValue(_stickerPacksMetaKey);
    return StickerPackRecord.decodeList(raw);
  }

  Future<void> saveStickerPackRecords(List<StickerPackRecord> records) =>
      setMetaValue(_stickerPacksMetaKey, StickerPackRecord.encodeList(records));

  /// Inserts or replaces a pack by its URI, keeping insertion order.
  Future<void> upsertStickerPackRecord(StickerPackRecord record) =>
      transaction(() async {
        final records = <StickerPackRecord>[...await stickerPackRecords()];
        final index = records.indexWhere((r) => r.uri == record.uri);
        if (index >= 0) {
          records[index] = record;
        } else {
          records.add(record);
        }
        await saveStickerPackRecords(records);
      });

  Future<void> deleteStickerPackRecord(String uri) => transaction(() async {
    final records = <StickerPackRecord>[...await stickerPackRecords()];
    records.removeWhere((r) => r.uri == uri);
    await saveStickerPackRecords(records);
  });

  Future<void> putStickerCache({
    required String key,
    required Uint8List bytes,
    required String mime,
  }) async {
    await transaction(() async {
      final resource = await stickerResource(bytes, mime);
      await into(stickerAliases).insertOnConflictUpdate(
        StickerAliasesCompanion.insert(digest: key, resourceId: resource.id),
      );
    });
    onCacheWrite?.call();
  }

  Future<({String mime, Uint8List bytes})?> stickerCache(String key) async {
    final row = await (select(stickerResources).join([
      innerJoin(
        stickerAliases,
        stickerAliases.resourceId.equalsExp(stickerResources.id),
      ),
    ])..where(stickerAliases.digest.equals(key))).getSingleOrNull();
    if (row == null) return null;
    final resource = row.readTable(stickerResources);
    return (mime: resource.mime, bytes: resource.image);
  }

  Future<void> deleteStickerCache(String key) => transaction(() async {
    final alias = await (select(
      stickerAliases,
    )..where((a) => a.digest.equals(key))).getSingleOrNull();
    if (alias == null) return;
    await delete(stickerAliases).delete(alias);
    await _forgetUnusedResource(alias.resourceId);
  });
}

/// Opens the per-account DB (`resonchat_<accountId>.sqlite3`).
///
/// Shared prefs live in [openAppPrefs] / `resonchat.sqlite3`, not here.
Future<AppDatabase> openAppDatabase({required String accountId}) async {
  final executor = await openAccountDatabaseConnection(accountId);
  return AppDatabase(executor);
}
