// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:xml/xml.dart' show XmlDocument, XmlElement;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/chat/replies.dart';
import 'package:resonchat/protocols/xmpp/connection/message_confirmation.dart';
import 'package:resonchat/protocols/xmpp/encryption/bounded.dart';
import 'package:resonchat/protocols/xmpp/encryption/control_policy.dart';
import 'package:resonchat/protocols/xmpp/encryption/eme.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_devices.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/muc/room_membership.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_inbound.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart';

/// What a send on a chosen track actually did.
///
/// [track] is the track that went out, never the one that was asked for.
/// When [blocked] is set, nothing was sent and [stanzaId] is null.
class SendOutcome {
  const SendOutcome({
    required this.stanzaId,
    required this.track,
    this.blocked,
  });

  /// Null when nothing was sent.
  final String? stanzaId;

  /// The track asked for, and — when [stanzaId] is set — the one used.
  final Track track;

  /// Why the message could not be sent, if it could not.
  final TrackBlocked? blocked;

  /// True when a stanza went out.
  bool get sent => stanzaId != null;
}

class _PqMessageOutcome {
  const _PqMessageOutcome({this.stanzaId, this.blocked});

  final String? stanzaId;
  final PqBlockReason? blocked;
}

TrackBlocked _trackBlockedForPq(PqBlockReason? reason) => switch (reason) {
  PqBlockReason.deviceListUnreadable => TrackBlocked.unknownPeers,
  PqBlockReason.noAnnouncedDevices => TrackBlocked.pqOmemoUnavailable,
  PqBlockReason.notReady ||
  PqBlockReason.invalidTarget ||
  PqBlockReason.undecidedDevice ||
  PqBlockReason.noTrustedDevice ||
  null => TrackBlocked.pqOmemoUnavailable,
};

XmlElement _stickerNodeElement(StickerStanzaNode node) =>
    XmlDocument.parse(stickerStanzaNodeToXml(node).toXml()).rootElement;

List<XMLNode> _stickerNodesXml(List<StickerStanzaNode> nodes) => [
  for (final node in nodes) stickerStanzaNodeToXml(node),
];

final _log = Logger('EncryptedSend');

/// Resolve recipients, review identities and send on the selected track.
mixin EncryptedSend on OmemoDevices {
  AppDatabase? get accountDb;
  int get connectionEpoch;
  ConnectionStatus get state;
  RoomMembership get membership;
  Future<List<Occupant>> roomCryptoMembers(String room);
  bool get sendReadReceipts;
  bool get sendDeliveryReceipts;

  void interruptPendingSends() => _confirmation?.interrupt();

  /// Sends [body] to [to] on exactly [track], or refuses.
  ///
  /// The single entry point for outbound chat messages. There is deliberately
  /// no variant that takes "any track that works": an argument like that is
  /// how a PQ message becomes plaintext without anybody deciding so.
  ///
  /// A blocked outcome means the message was not sent and the caller must
  /// ask the user. It does not retry on a different track.
  Future<SendOutcome> sendOnTrack(
    JID to,
    String body, {
    required Track track,
    bool requestReceipt = true,
    String? replyTo,
    String? quoteBody,
    String? quoteAuthor,
    String? oobUrl,
    String? threadId,
    String? threadParent,
    String? correctionId,

    /// Pre-allocated origin-id from [allocateStanzaId]; generated when null.
    String? originId,

    /// `chat` for 1:1; `groupchat` for XEP-0045 room messages (Conversations).
    String messageType = 'chat',

    RoomRecipient? privateRecipient,

    /// XEP-0449 sticker shape: marker + file-sharing travel with the body on
    /// the chosen track instead of an ordinary attachment.
    StickerSendShape? sticker,

    /// XEP-0447 descriptions for ordinary attachments. PQ OMEMO2 places these
    /// inside the SCE envelope; classic OMEMO intentionally does not expose
    /// the metadata on the wire.
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],

    /// Recheck devices and membership after any upload or confirmation.
    ReviewTrustFn? onTrustRequired,
  }) async {
    if (privateRecipient != null) {
      if (track != Track.none) throw RoomSendFailure.encryption;
      final epoch = connectionEpoch;
      if (messageType != 'chat' ||
          !privateRecipient.verified ||
          to != privateRecipient.address ||
          await membership.privateRecipient(
                privateRecipient.room,
                privateRecipient.nick,
              ) !=
              privateRecipient ||
          epoch != connectionEpoch ||
          state != ConnectionStatus.connected) {
        throw RoomSendFailure.recipient;
      }
    }
    // Groupchat: public/anonymous → plaintext; private+non-anonymous →
    // OMEMO (and PQ when every member is fully PQ-capable) to real JIDs.
    if (messageType == 'groupchat') {
      return sendGroupchatOnTrack(
        to.toBare(),
        body,
        track: track,
        replyTo: replyTo,
        quoteBody: quoteBody,
        oobUrl: oobUrl,
        threadId: threadId,
        threadParent: threadParent,
        correctionId: correctionId,
        originId: originId,
        sticker: sticker,
        fileSharingNodes: fileSharingNodes,
        onTrustRequired: onTrustRequired,
      );
    }

    if (track != Track.none && fingerprintTrust != null) {
      if (await _wireTargets(
            to.toBare().toString(),
            track,
            false,
            onTrustRequired,
          ) ==
          null) {
        return SendOutcome(
          stanzaId: null,
          track: track,
          blocked: TrackBlocked.unknownPeers,
        );
      }
    } else if (track == Track.omemo) {
      final resolution = await resolveDirectTrack(to, track);
      if (!resolution.canSend) {
        return SendOutcome(
          stanzaId: null,
          track: track,
          blocked: resolution.blocked,
        );
      }
    }

    // The fallback body a plain-text reader sees. Built here because it has to
    // be the same text that goes into the encrypted payload and the one we
    // strip on the way back in — computing it twice is how a reply arrives with
    // its own first line quoted.
    final fallback = replyTo == null || quoteBody == null
        ? null
        : buildReplyFallback(quoteBody, body);
    final wireBody = fallback?.wireBody ?? body;

    // moxxmpp MessageManager omits <body/> when OOBData is present, so OMEMO
    // / PQ must carry the share URL in the encrypted body only. Plaintext can
    // send both (Conversations does).
    final wireOob = track == Track.none ? oobUrl : null;

    final actualBody = sticker?.cleartextBody ?? wireBody;
    final stickerNodes =
        sticker?.encryptedPayloadNodes ?? const <StickerStanzaNode>[];
    final String? stanzaId;
    PqBlockReason? pqBlockReason;
    switch (track) {
      case Track.pqOmemo:
        final result = await _sendPqMessage(
          to,
          actualBody,
          requestReceipt: requestReceipt,
          replyTo: replyTo,
          replyFallback: fallback,
          threadId: threadId,
          threadParent: threadParent,
          correctionId: correctionId,
          originId: originId,
          stickerNodes: stickerNodes,
          fileSharingNodes: fileSharingNodes,
        );
        stanzaId = result.stanzaId;
        pqBlockReason = result.blocked;
      case Track.omemo:
        stanzaId = await _sendOmemoMessage(
          to,
          actualBody,
          requestReceipt: requestReceipt,
          replyTo: replyTo,
          replyFallback: fallback,
          threadId: threadId,
          threadParent: threadParent,
          correctionId: correctionId,
          originId: originId,
          stickerNodes: stickerNodes,
        );
      case Track.none:
        stanzaId = await _sendUnencryptedMessage(
          to,
          actualBody,
          privateMessage: privateRecipient != null,
          requestReceipt: requestReceipt,
          replyTo: replyTo,
          replyFallback: fallback,
          oobUrl: wireOob,
          threadId: threadId,
          threadParent: threadParent,
          correctionId: correctionId,
          originId: originId,
          stickerNodes: stickerNodes,
        );
    }

    // A track that was judged sendable can still fail at the last moment —
    // a bundle goes stale between the check and the send. Returning the
    // requested track with a null stanza id says "nothing went out" without
    // pretending a different track was substituted.
    if (stanzaId == null) {
      return SendOutcome(
        stanzaId: null,
        track: track,
        blocked: switch (track) {
          Track.pqOmemo => _trackBlockedForPq(pqBlockReason),
          Track.omemo => TrackBlocked.omemoUnavailable,
          Track.none => TrackBlocked.unreachableDevices,
        },
      );
    }
    return SendOutcome(stanzaId: stanzaId, track: track);
  }

  /// The effective control-event policy for [chatJid], when known.
  Future<ControlEventPolicy?> controlPolicyFor(String chatJid) =>
      resolveControlEventPolicy(
        db: accountDb,
        chatJid: chatJid,
        globalTrack: appPrefs.globalTrack,
      );

  /// Recipients for a control-event send, using the same capability/trust
  /// resolution as encrypted chat messages. Returns null when resolution
  /// blocks the send.
  Future<List<String>?> controlRecipientsFor(
    String target,
    Track track, {
    required bool group,
  }) async {
    if (!group) {
      if (fingerprintTrust == null) return [target];
      return _wireTargets(target, track, false, null);
    }
    return fingerprintTrust == null
        ? await encryptionMembers(target)
        : await _wireTargets(target, track, true, null);
  }

  /// Sends metadata-only SCE content on the OMEMO2 track.
  ///
  /// Reuses the existing PQ device/trust resolution. A blocked device list,
  /// untrusted session or transport failure returns false and the caller
  /// must not retry in the clear: there is no plaintext fallback here.
  Future<bool> sendPqControlStanza(
    JID to, {
    required bool groupchat,
    required List<XmlElement> content,
    required MessageProcessingHint hint,
    String? body,
  }) async {
    final pq = pqOmemo;
    final connection = this.connection;
    final own = myJid;
    if (pq == null ||
        !pq.ready ||
        connection == null ||
        own == null ||
        content.isEmpty) {
      return false;
    }
    final target = to.toBare().toString();
    final self = !groupchat && target.toLowerCase() == own.toLowerCase();
    final List<String> recipients;
    if (groupchat) {
      final members = fingerprintTrust == null
          ? await encryptionMembers(target)
          : await _wireTargets(target, Track.pqOmemo, true, null);
      if (members == null || members.isEmpty) return false;
      recipients = members;
    } else if (self || fingerprintTrust == null) {
      recipients = [target];
    } else {
      final members = await _wireTargets(target, Track.pqOmemo, false, null);
      if (members == null || members.isEmpty) return false;
      recipients = members;
    }

    final PqSendResult result;
    try {
      result = await pq.encrypt(
        recipients: recipients,
        to: target,
        body: body,
        extraContent: content,
        acceptEmpty: self,
      );
    } catch (e, st) {
      _log.warning('PQ control encryption for $target failed', e, st);
      return false;
    }
    final encrypted = result.message;
    if (encrypted == null) {
      _log.warning(
        'PQ control for $target blocked: '
        '${result.blockedReason?.name} ${result.blockedJid ?? ''}',
      );
      return false;
    }
    try {
      await connection.sendStanza(
        StanzaDetails(
          Stanza.message(
            to: to.toString(),
            type: groupchat ? 'groupchat' : 'chat',
            children: [
              if (body != null) MessageBodyData(pqo.omemo2FallbackBody).toXML(),
              PqEncryptedData(encrypted).toXml(),
              hint.toXML(),
              const EmeData(Track.pqOmemo, name: pqo.omemo2EmeName).toXML(),
            ],
          ),
          awaitable: false,
          shouldEncrypt: false,
        ),
      );
      return true;
    } catch (e, st) {
      _log.warning('PQ control send to $target failed', e, st);
      return false;
    }
  }

  /// Capability hint for the track picker. Sending checks live recipients.
  Future<TrackResolution> resolveGroupchatTrack({
    required String roomJid,
    required Track requested,
  }) async {
    if (requested == Track.none) {
      return const TrackResolution(track: Track.none, blocked: null);
    }
    final targets = await _groupCryptoTargets(roomJid, requested);
    return _resolveGroupTargets(targets, requested);
  }

  Future<TrackResolution> _resolveGroupTargets(
    List<String> targets,
    Track requested,
  ) async {
    if (targets.isEmpty) {
      return TrackResolution(
        track: requested,
        blocked: TrackBlocked.unknownPeers,
      );
    }
    if (requested == Track.pqOmemo) {
      final blocked = await _roomPqBlockReason(targets);
      return TrackResolution(track: Track.pqOmemo, blocked: blocked);
    }
    // Standard: member real JIDs are enough to attempt; encrypt failure is
    // reported after send, same as a stale 1:1 bundle.
    return const TrackResolution(track: Track.omemo, blocked: null);
  }

  /// Prepare all identities, including our other devices. A review never
  /// authorizes an unseen member or a different track. The wire path repeats
  /// this check because an upload can outlive the original roster.
  Future<List<String>?> prepareEncryptedSend(
    String target,
    Track track, {
    required bool group,
    ReviewTrustFn? review,
    bool warmOnly = false,
  }) async {
    final own = myJid;
    final trust = fingerprintTrust;
    final db = accountDb;
    final epoch = connectionEpoch;
    if (own == null || trust == null || db == null || track == Track.none) {
      throw const SendKeysUnavailable();
    }
    final members = group ? await encryptionMembers(target) : [target];
    if (members.isEmpty) throw const SendKeysUnavailable();
    final announced = <String, Set<int>>{};
    final memberSet = members.toSet();
    final owners = {...memberSet, own};
    final revisions = {for (final jid in owners) jid: deviceRevision(jid)};
    void checkDevices() {
      if (epoch != connectionEpoch ||
          owners.any((jid) => revisions[jid] != deviceRevision(jid))) {
        throw const SendKeysUnavailable();
      }
    }

    await forEachBounded(owners, kBundleFetchConcurrency, (String jid) async {
      announced[jid] = await prepareDevicesForSend(jid, track);
    });
    checkDevices();
    if (announced.length != owners.length) {
      throw const SendKeysUnavailable();
    }
    // A PQ self-chat with no other devices still has a local copy.
    final selfChat = !group && track == Track.pqOmemo && target == own;
    final missing = {
      for (final jid in members)
        if (!selfChat && announced[jid]!.isEmpty) jid,
    };
    final consent = group ? GroupConsent(db, target, track) : null;
    final state = await consent?.reconcile(memberSet, missing);
    if (warmOnly) return members;
    final skipped = state?.excluded ?? <String>{};
    final added = state?.added ?? <String>{};
    var needsReview =
        missing.difference(skipped).isNotEmpty ||
        (added.isNotEmpty && !await trust.blindTrustEnabled());
    for (final entry in announced.entries) {
      final jid = entry.key;
      if (entry.value.isEmpty) continue;
      final rows = await trust.identitiesFor(
        jid,
        omemo2: track == Track.pqOmemo,
      );
      final active = rows.where(
        (r) => r.active && entry.value.contains(r.deviceId),
      );
      if (active.length != entry.value.length) {
        invalidateCapabilities(JID.fromString(jid));
        throw const SendKeysUnavailable();
      }
      if (active.any(
            (r) => OmemoTrust.parse(r.trust) == FingerprintTrust.undecided,
          ) ||
          (jid != own &&
              !active.any((r) => OmemoTrust.parse(r.trust).allowsEncrypt))) {
        needsReview = true;
      }
    }
    // A long bundle fetch can span an affiliation update even if no
    // confirmation was required. Never submit the old recipient list.
    if (group) {
      final current = await encryptionMembers(target);
      if (current.length != members.length || !memberSet.containsAll(current)) {
        throw const SendKeysUnavailable();
      }
    }
    checkDevices();
    if (needsReview) {
      if (review == null ||
          !await review(
            SendReview(
              track: track,
              members: members,
              group: group,
              added: added,
              keyless: missing,
              excluded: skipped,
            ),
          )) {
        return null;
      }
      if (epoch != connectionEpoch) throw const SendKeysUnavailable();
      await consent?.approve(members);
      final confirmed = await prepareEncryptedSend(target, track, group: group);
      if (confirmed == null) throw const SendKeysUnavailable();
      return confirmed;
    }
    final recipients = members.where((jid) => !skipped.contains(jid)).toList();
    if (recipients.isEmpty) throw const SendKeysUnavailable();
    if (added.isNotEmpty) {
      await consent?.approve(members);
      checkDevices();
    }
    return recipients;
  }

  Future<List<String>?> _wireTargets(
    String target,
    Track track,
    bool group,
    ReviewTrustFn? review,
  ) async {
    try {
      return await prepareEncryptedSend(
        target,
        track,
        group: group,
        review: review,
      );
    } on SendKeysUnavailable {
      return null;
    }
  }

  Future<List<String>> encryptionMembers(String room) async => mucCryptoTargets(
    occupants: await roomCryptoMembers(room),
    ourBareJid: myJid,
  );

  Future<List<String>> _groupCryptoTargets(String room, Track track) async {
    final members = await encryptionMembers(room);
    final db = accountDb;
    final trust = fingerprintTrust;
    if (db == null || trust == null || members.isEmpty) return members;
    final consent = GroupConsent(db, room, track);
    final skipped = await consent.excluded();
    if (skipped.isEmpty) return members;
    final missing = <String>{};
    for (final jid in skipped.intersection(members.toSet())) {
      final rows = await trust.identitiesFor(
        jid,
        omemo2: track == Track.pqOmemo,
      );
      if (!rows.any((r) => r.active && r.deviceId != 0)) missing.add(jid);
    }
    await consent.reconcile(members.toSet(), missing);
    return members.where((jid) => !missing.contains(jid)).toList();
  }

  /// Groupchat send: plaintext, standard OMEMO, or PQ to member real JIDs.
  Future<SendOutcome> sendGroupchatOnTrack(
    JID roomBare,
    String body, {
    required Track track,
    String? replyTo,
    String? quoteBody,
    String? oobUrl,
    String? threadId,
    String? threadParent,
    String? correctionId,

    /// Pre-allocated origin-id from [allocateStanzaId]; generated when null.
    String? originId,

    /// XEP-0449 sticker shape, when the room message is a sticker.
    StickerSendShape? sticker,

    /// XEP-0447 descriptions for ordinary attachments.
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
    ReviewTrustFn? onTrustRequired,
  }) async {
    final fallback = replyTo == null || quoteBody == null
        ? null
        : buildReplyFallback(quoteBody, body);
    final wireBody = fallback?.wireBody ?? body;
    final actualBody = sticker?.cleartextBody ?? wireBody;
    final stickerNodes =
        sticker?.encryptedPayloadNodes ?? const <StickerStanzaNode>[];

    if (track == Track.none) {
      final stanzaId = await _sendUnencryptedMessage(
        roomBare,
        actualBody,
        requestReceipt: false,
        replyTo: replyTo,
        replyFallback: fallback,
        oobUrl: oobUrl,
        threadId: threadId,
        threadParent: threadParent,
        correctionId: correctionId,
        messageType: 'groupchat',
        originId: originId,
        stickerNodes: stickerNodes,
      );
      if (stanzaId == null) {
        return const SendOutcome(
          stanzaId: null,
          track: Track.none,
          blocked: TrackBlocked.unreachableDevices,
        );
      }
      return SendOutcome(stanzaId: stanzaId, track: Track.none);
    }

    final targets = fingerprintTrust == null
        ? await encryptionMembers(roomBare.toString())
        : await _wireTargets(
                roomBare.toString(),
                track,
                true,
                onTrustRequired,
              ) ??
              <String>[];
    final resolution = targets.isEmpty
        ? TrackResolution(track: track, blocked: TrackBlocked.unknownPeers)
        : track == Track.pqOmemo
        ? const TrackResolution(track: Track.pqOmemo, blocked: null)
        : await _resolveGroupTargets(targets, track);
    if (!resolution.canSend) {
      return SendOutcome(
        stanzaId: null,
        track: track,
        blocked: resolution.blocked,
      );
    }

    if (track == Track.pqOmemo) {
      final result = await _sendPqMessage(
        roomBare,
        actualBody,
        roomMembers: targets,
        replyTo: replyTo,
        replyFallback: fallback,
        threadId: threadId,
        threadParent: threadParent,
        correctionId: correctionId,
        originId: originId,
        stickerNodes: stickerNodes,
        fileSharingNodes: fileSharingNodes,
      );
      final stanzaId = result.stanzaId;
      if (stanzaId == null) {
        return SendOutcome(
          stanzaId: null,
          track: Track.pqOmemo,
          blocked: _trackBlockedForPq(result.blocked),
        );
      }
      return SendOutcome(stanzaId: stanzaId, track: Track.pqOmemo);
    }

    // Track.omemo — Conversations ENCRYPTION_AXOLOTL for private non-anon.
    final stanzaId = await _sendGroupOmemoMessage(
      roomBare,
      actualBody,
      recipientJids: targets,
      replyTo: replyTo,
      replyFallback: fallback,
      threadId: threadId,
      threadParent: threadParent,
      correctionId: correctionId,
      originId: originId,
      stickerNodes: stickerNodes,
    );
    if (stanzaId == null) {
      return const SendOutcome(
        stanzaId: null,
        track: Track.omemo,
        blocked: TrackBlocked.omemoUnavailable,
      );
    }
    return SendOutcome(stanzaId: stanzaId, track: Track.omemo);
  }

  /// Group PQ: each member needs a non-empty OMEMO2 device list (PQ OMEMO
  /// only — not ∩ with classic devices).
  Future<TrackBlocked?> _roomPqBlockReason(List<String> memberJids) async {
    if (!pqOmemoReady) return TrackBlocked.pqOmemoUnavailable;
    // Unchecked or failed lookups must block sending. Report the first
    // refusal in member order even if later requests finished earlier.
    final blocked = List<TrackBlocked?>.filled(
      memberJids.length,
      TrackBlocked.unknownPeers,
    );
    var stop = false;
    await forEachBounded(
      memberJids.indexed.takeWhile((_) => !stop),
      kBundleFetchConcurrency,
      (entry) async {
        final (index, jid) = entry;
        final result = await resolveDirectTrack(
          JID.fromString(jid),
          Track.pqOmemo,
        );
        blocked[index] = result.blocked;
        if (!result.canSend) stop = true;
      },
    );
    return blocked.nonNulls.firstOrNull;
  }

  MessageConfirmation? get _confirmation => connection
      ?.getManagerById<MessageConfirmation>(MessageConfirmation.managerId);

  Future<String> _sendMessage(String id, Future<void> Function() enqueue) {
    final confirmation = _confirmation;
    if (confirmation == null || state != ConnectionStatus.connected) {
      throw StateError('not connected');
    }
    return confirmation.send(id, enqueue);
  }

  /// OMEMO groupchat to [roomBare], keys for [recipientJids] (member real JIDs).
  Future<String?> _sendGroupOmemoMessage(
    JID roomBare,
    String body, {
    required List<String> recipientJids,
    String? replyTo,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
  }) async {
    final connection = this.connection;
    if (connection == null) throw StateError('not connected');
    if (recipientJids.isEmpty) return null;
    final id = originId ?? allocateStanzaId();
    final children = <XMLNode>[
      MessageBodyData(body).toXML(),
      StableIdData(id, const []).toOriginIdElement(),
      if (correctionId != null) LastMessageCorrectionData(correctionId).toXML(),
      if (replyTo != null && replyFallback != null)
        ...replyNodes(targetId: replyTo, fallback: replyFallback),
      if (threadId != null && threadId.isNotEmpty)
        threadNode(id: threadId, parent: threadParent ?? ''),
      ..._stickerNodesXml(stickerNodes),
      if (sendReadReceipts &&
          membership.isPrivateNonAnonymous(roomBare.toBare().toString()))
        const MarkableData(true).toXML(),
    ];
    try {
      return await _sendMessage(
        id,
        () => connection.sendStanza(
          StanzaDetails(
            Stanza.message(
              to: roomBare.toString(),
              id: id,
              type: 'groupchat',
              children: children,
            ),
            awaitable: false,
            forceEncryption: true,
            omemoRecipientJids: recipientJids,
          ),
        ),
      );
    } catch (e) {
      _log.warning('OMEMO groupchat to $roomBare failed: $e');
      return null;
    }
  }

  /// SCE content elements of an outgoing PQ message besides the body
  /// (monocles `message.getPayloads()` minus processing hints).
  List<XmlElement> _pqExtraContent({
    String? replyTo,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
  }) {
    XmlElement element(XMLNode node) =>
        XmlDocument.parse(node.toXml()).rootElement;
    return [
      if (correctionId != null)
        element(LastMessageCorrectionData(correctionId).toXML()),
      if (replyTo != null && replyFallback != null)
        for (final node in replyNodes(
          targetId: replyTo,
          fallback: replyFallback,
        ))
          element(node),
      if (threadId != null && threadId.isNotEmpty)
        element(threadNode(id: threadId, parent: threadParent ?? '')),
      for (final node in stickerNodes) _stickerNodeElement(node),
      for (final node in fileSharingNodes) _stickerNodeElement(node),
    ];
  }

  /// For groupchat the SCE destination is the room, but keys go to its members.
  Future<_PqMessageOutcome> _sendPqMessage(
    JID to,
    String body, {
    List<String>? roomMembers,
    bool requestReceipt = true,
    String? replyTo,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
  }) async {
    final pq = pqOmemo;
    if (pq == null || !pq.ready) {
      return const _PqMessageOutcome(blocked: PqBlockReason.notReady);
    }
    if (roomMembers != null && roomMembers.isEmpty) {
      return const _PqMessageOutcome(blocked: PqBlockReason.invalidTarget);
    }

    final target = to.toBare().toString();
    final isGroup = roomMembers != null;
    final withSelf = !isGroup && target.toLowerCase() == myJid?.toLowerCase();
    final result = await pq.encrypt(
      recipients: roomMembers ?? [target],
      to: target,
      body: body,
      extraContent: _pqExtraContent(
        replyTo: replyTo,
        replyFallback: replyFallback,
        threadId: threadId,
        threadParent: threadParent,
        correctionId: correctionId,
        stickerNodes: stickerNodes,
        fileSharingNodes: fileSharingNodes,
      ),
      acceptEmpty: withSelf,
    );
    final encrypted = result.message;
    if (encrypted == null) {
      _log.warning(
        'PQ send to $target blocked: ${result.blockedReason?.name} '
        '${result.blockedJid ?? ''}',
      );
      return _PqMessageOutcome(
        blocked: result.blockedReason ?? PqBlockReason.noTrustedDevice,
      );
    }

    final mm = connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null) throw StateError('not connected');
    final id = originId ?? allocateStanzaId();

    // monocles generateOmemo2Chat: reply, thread and every other content
    // element are inside the SCE envelope; outside is only routing, the
    // receipt request, markable, origin-id, the store hint and EME. Without
    // shouldEncrypt:false the OmemoManager re-wraps the fallback body.
    final stanzaId = await _sendMessage(
      id,
      () => mm.sendMessage(
        to,
        TypedMap<StanzaHandlerExtension>.fromList([
          const MessageBodyData(pqo.omemo2FallbackBody),
          MessageIdData(id),
          StableIdData(id, const []),
          if (!isGroup && requestReceipt && sendDeliveryReceipts && !withSelf)
            const MessageDeliveryReceiptData(true),
          if (sendReadReceipts &&
              (!isGroup || membership.isPrivateNonAnonymous(target)))
            const MarkableData(true),
          const EmeData(Track.pqOmemo, name: pqo.omemo2EmeName),
          PqEncryptedData(encrypted),
        ]),
        type: isGroup ? 'groupchat' : 'chat',
        shouldEncrypt: false,
      ),
    );
    return _PqMessageOutcome(stanzaId: stanzaId);
  }

  /// Sends on the standard OMEMO track.
  ///
  /// No EME element here on purpose: moxxmpp's OmemoManager adds the
  /// declaration itself, and only once it has actually encrypted the stanza.
  /// Adding a second one from this side would either duplicate the element
  /// or, worse, claim encryption on a message that went out in plaintext.
  ///
  /// The caller has selected the standard track. A later change to the
  /// capability cache must never turn this into a plaintext send.
  Future<String?> _sendOmemoMessage(
    JID to,
    String body, {
    bool requestReceipt = true,
    String? replyTo,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
  }) async {
    final mm = connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null) throw StateError('not connected');
    final id = originId ?? allocateStanzaId();
    final thread = _threadExt(threadId, threadParent);
    return await _sendMessage(
      id,
      () => mm.sendMessage(
        to,
        TypedMap<StanzaHandlerExtension>.fromList([
          MessageBodyData(body),
          MessageIdData(id),
          StableIdData(id, const []),
          if (correctionId != null) LastMessageCorrectionData(correctionId),
          if (replyTo != null && replyFallback != null)
            ReplyData(
              replyTo,
              body: body,
              start: replyFallback.start,
              end: replyFallback.end,
            ),
          ?thread,
          if (requestReceipt && sendDeliveryReceipts)
            const MessageDeliveryReceiptData(true),
          if (sendReadReceipts) const MarkableData(true),
          if (stickerNodes.isNotEmpty)
            OutboundStickerData(_stickerNodesXml(stickerNodes)),
        ]),
        forceEncryption: true,
        type: 'chat',
      ),
    );
  }

  /// Sends a plaintext XEP-0297 user forward to [to].
  ///
  /// Outer body is empty (XEP allows it); the payload is [original] wrapped
  /// in `<forwarded/>`. Never encrypts.
  Future<String?> sendPlaintextForward(
    JID to, {
    required Stanza original,
    DateTime? receivedAt,
    String messageType = 'chat',
    String? originId,
    String outerBody = '',
  }) async {
    final connection = this.connection;
    if (connection == null) throw StateError('not connected');
    final id = originId ?? allocateStanzaId();
    final isGroup = messageType == 'groupchat';
    final children = <XMLNode>[
      // XEP-0297 §3.2: outer message SHOULD contain a body (may be empty).
      MessageBodyData(outerBody).toXML(),
      StableIdData(id, const []).toOriginIdElement(),
      packForwardedMessage(original: original, receivedAt: receivedAt),
      if (sendDeliveryReceipts && !isGroup)
        MessageDeliveryReceiptData(true).toXML(),
      if (sendReadReceipts &&
          (!isGroup ||
              membership.isPrivateNonAnonymous(to.toBare().toString())))
        const MarkableData(true).toXML(),
    ];
    return await _sendMessage(
      id,
      () => connection.sendStanza(
        StanzaDetails(
          Stanza.message(
            to: to.toString(),
            id: id,
            type: messageType,
            children: children,
          ),
          awaitable: false,
          shouldEncrypt: false,
        ),
      ),
    );
  }

  Future<String?> _sendUnencryptedMessage(
    JID to,
    String body, {
    bool privateMessage = false,
    bool requestReceipt = true,
    String? replyTo,
    ReplyFallback? replyFallback,
    String? oobUrl,
    String? threadId,
    String? threadParent,
    String? correctionId,

    /// `chat` (1:1) or `groupchat` (XEP-0045 to bare room).
    String messageType = 'chat',
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
  }) async {
    final connection = this.connection;
    if (connection == null) throw StateError('not connected');
    final id = originId ?? allocateStanzaId();

    // Built here rather than through MessageManager so `shouldEncrypt: false`
    // is stated on the stanza itself.
    //
    // The alternative — flipping a shared flag that the `shouldEncrypt` hook
    // reads — makes the decision depend on which send happens to be in flight
    // at the moment the hook runs. A plaintext send racing an encrypted one to
    // the same contact would then take the wrong one with it. Per-stanza is
    // the only place this can be decided without a race.
    final isGroup = messageType == 'groupchat';
    final children = <XMLNode>[
      MessageBodyData(body).toXML(),
      StableIdData(id, const []).toOriginIdElement(),
      if (correctionId != null) LastMessageCorrectionData(correctionId).toXML(),
      if (replyTo != null && replyFallback != null)
        ...replyNodes(targetId: replyTo, fallback: replyFallback),
      if (threadId != null && threadId.isNotEmpty)
        threadNode(id: threadId, parent: threadParent ?? ''),
      if (oobUrl != null && oobUrl.isNotEmpty) OOBData(oobUrl, null).toXML(),
      ..._stickerNodesXml(stickerNodes),
      if (privateMessage) MucPrivateMessageData.marker(),
      // XEP-0184 receipts are 1:1. A private non-anonymous room does take
      // XEP-0333 `<markable/>` so members can answer with `<displayed/>`
      // (Conversations `isPrivateAndNonAnonymous`).
      if (requestReceipt && sendDeliveryReceipts && !isGroup)
        MessageDeliveryReceiptData(true).toXML(),
      if (!privateMessage &&
          sendReadReceipts &&
          (!isGroup ||
              membership.isPrivateNonAnonymous(to.toBare().toString())))
        const MarkableData(true).toXML(),
    ];
    return await _sendMessage(
      id,
      () => connection.sendStanza(
        StanzaDetails(
          Stanza.message(
            to: to.toString(),
            id: id,
            type: messageType,
            children: children,
          ),
          awaitable: false,
          shouldEncrypt: false,
        ),
      ),
    );
  }

  /// Optional [ThreadData] for MessageManager extension maps.
  ThreadData? _threadExt(String? threadId, String? threadParent) {
    final id = threadId?.trim() ?? '';
    if (id.isEmpty) return null;
    return ThreadData(id: id, parent: threadParent?.trim() ?? '');
  }
}
