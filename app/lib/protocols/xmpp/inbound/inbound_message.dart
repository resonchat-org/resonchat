// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Decrypted inbound chat message DTO (wire/event mapping → domain).

import 'package:moxxmpp/moxxmpp.dart' show CarbonDirection, JID, ThreadData;

import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/forward_info.dart';
import 'package:resonchat/protocols/xmpp/inbound/reaction_update.dart';
import 'package:resonchat/protocols/xmpp/inbound/reply_info.dart';

/// One XEP-0171 translation on an inbound message.
class InboundTranslation {
  const InboundTranslation({
    required this.lang,
    required this.text,
    this.sourceLang = '',
    this.engine = '',
  });

  final String lang;
  final String text;
  final String sourceLang;
  final String engine;
}

/// Local decryptor evidence. Device numbers alone can be reused.
typedef DecryptedSender = ({String jid, int deviceId, String fingerprint});

/// Decrypted inbound chat message, either track or plaintext.
class InboundMessage {
  InboundMessage({
    required this.from,
    required this.body,
    required this.stanzaId,
    this.to,
    this.type,
    this.privateIdentity = '',
    this.encryptionError,
    this.decrypted = false,
    this.decryptedSender,
    this.authenticated = false,
    this.carbonDirection,
    this.archivePurpose,
    this.archiveQueryId,
    this.archiveTimestamp,
    this.archiveId,
    this.markable = false,
    this.track,
    this.originId,
    this.reactions,
    this.retracts,
    this.retractionTombstone = false,
    this.retractedStamp,
    this.moderated = false,
    this.moderatedBy,
    this.moderationReason,
    this.roomStanzaId,
    this.corrects,
    this.reply,
    this.thread,
    this.forward,
    this.mediaUrl = '',
    this.mediaMime = '',
    this.mediaName = '',
    this.translations = const [],
    this.peerTrans,
  });

  /// Sent carbons and archived outbound messages belong to the recipient.
  String chatJidFor(String? ownBare) {
    if (isOwnCopy(ownBare) && to != null) {
      return to!.toBare().toString();
    }
    return from.toBare().toString();
  }

  /// Notes to self can arrive live, in either carbon direction, and in MAM.
  /// They are reflections only if we have an outgoing row for the same id.
  bool selfAddressed(String? ownBare) =>
      type != 'groupchat' &&
      from.toBare().toString() == ownBare &&
      (to == null || to!.toBare().toString() == ownBare);

  bool isOwnCopy(String? ownBare) =>
      !selfAddressed(ownBare) &&
      (carbonDirection == CarbonDirection.sent ||
          (fromArchive && from.toBare().toString() == ownBare));

  bool validFor(String? ownBare) {
    if (isCarbonCopy) {
      if (ownBare == null || fromArchive || to == null || type == 'groupchat') {
        return false;
      }
      final mine = from.toBare().toString() == ownBare;
      return carbonDirection == CarbonDirection.sent
          ? mine && encryptionError == null
          : to!.toBare().toString() == ownBare;
    }
    if (!fromArchive || ownBare == null || type == 'groupchat') return true;
    if (from.toBare().toString() == ownBare) return to != null;
    return to == null || to!.toBare().toString() == ownBare;
  }

  String get storageId =>
      (originId ?? '').isNotEmpty ? originId! : stanzaId ?? '';

  final JID from;

  /// The original `to` of the stanza, when present.
  ///
  /// Needed for archived copies of our own outbound messages: [from] is us,
  /// so the conversation is [to], not [from].
  final JID? to;

  /// Stanza `type` (`chat`, `groupchat`, …). Rooms are marked from
  /// `groupchat` rather than from guessing the JID.
  final String? type;

  /// Snapshot of the *sender* at delivery. Never apply this to outgoing copies.
  final String privateIdentity;

  final String body;

  /// The stanza id, needed to acknowledge delivery (XEP-0184).
  final String? stanzaId;

  /// Non-null when decryption failed; [body] is then empty and the UI
  /// must render an "unable to decrypt" placeholder (never drop it).
  final Object? encryptionError;

  /// The local decryptor actually opened this content. A sender's EME label
  /// alone must never authorize replacing a failed delivery.
  final bool decrypted;
  final DecryptedSender? decryptedSender;

  /// The payload came out of an authenticated SCE envelope, so control
  /// elements inside it are end-to-end authenticated. Legacy OMEMO opens the
  /// body but leaves metadata outside; MAM and Carbon only prove forwarding.
  final bool authenticated;

  /// Direction authenticated by the XEP-0280 wrapper, not inferred from body.
  final CarbonDirection? carbonDirection;
  bool get isCarbonCopy => carbonDirection != null;

  final ArchivePurpose? archivePurpose;
  final String? archiveQueryId;
  bool get fromArchive => archivePurpose != null;
  bool get catchUp => fromArchive && archivePurpose != ArchivePurpose.history;

  /// Original time from MAM or XEP-0203 delayed delivery.
  final DateTime? archiveTimestamp;

  /// MAM `<result id='…'/>` — the RSM cursor id for catch-up paging.
  final String? archiveId;

  /// True when the stanza carried XEP-0333 `<markable/>`.
  final bool markable;

  /// The sender's own stable id for this message (XEP-0359 origin-id).
  ///
  /// Preferred over [stanzaId] for addressing the message, because the server's
  /// id changes when the message is archived and replayed, while the origin-id
  /// does not. Null when the sender published no stable id — which happens with
  /// some clients, so callers must have a fallback rather than assume one.
  final String? originId;

  /// The reply metadata this message carries (XEP-0461), or null.
  ///
  /// Holds the quoted text as well as the target, because the quote has to be
  /// stored rather than looked up: the quoted message is the one most likely to
  /// be retracted, and a quote that empties out when its target is deleted is
  /// worse than no quote.
  final ReplyInfo? reply;

  /// RFC 6121 `<thread/>` (monocles message threads), or null.
  final ThreadData? thread;

  /// Plaintext XEP-0297 user-forward payload, or null.
  ///
  /// Distinct from [reply]: a forward may point at another conversation.
  final ForwardInfo? forward;

  /// The id of an earlier message this stanza retracts (XEP-0424).
  ///
  /// Null on a tombstone: that stanza *is* the retracted message.
  final String? retracts;

  /// True when the archive replaced this message with a `<retracted/>` tombstone.
  final bool retractionTombstone;

  /// When the retraction happened, from a tombstone's `stamp`.
  final DateTime? retractedStamp;

  /// True when this retraction came through a verified XEP-0425 moderation
  /// from the room itself, rather than a self-retraction.
  final bool moderated;

  /// Moderator nick when this retraction is XEP-0425. Null for a self-retract.
  final String? moderatedBy;

  /// Reason a moderator gave (XEP-0425). Null when they gave none.
  ///
  /// A blank reason is stored as null so the transcript can omit the reason
  /// clause entirely — no comma, no label, no colon.
  final String? moderationReason;

  /// Stanza-id assigned by the room (XEP-0359), when [type] is `groupchat`.
  final String? roomStanzaId;

  /// The id of an earlier message this stanza corrects (XEP-0308).
  ///
  /// Not null only when a correction actually applies to something we can name.
  final String? corrects;

  /// A reaction broadcast carried by this same stanza, if any.
  ///
  /// Reactions arrive in their own message, but a client may attach one to a
  /// copy of the message. Kept here so the storage layer handles one shape.
  final ReactionUpdate? reactions;

  /// HTTP File Upload / OOB share URL when this message carries a file.
  final String mediaUrl;

  /// MIME hint when known; may be empty until download/sniff.
  final String mediaMime;

  /// Original file name when known.
  final String mediaName;

  /// XEP-0171 translations carried on the stanza.
  final List<InboundTranslation> translations;

  /// Peer Message Translation marker + payload, when present.
  ///
  /// Consumed by storage (merged under the parent); not shown as its own bubble.
  final PeerTransData? peerTrans;

  /// Which track the decryptor handled, falling back to the EME declaration.
  ///
  /// Null when the sender declared an encryption scheme we do not
  /// implement, or none at all. It is deliberately independent of whether
  /// [body] decrypted: a message encrypted for someone else is still labelled
  /// with the track that was used, because that is the informative part.
  final Track? track;
}
