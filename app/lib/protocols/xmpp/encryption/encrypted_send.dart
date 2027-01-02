// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:xml/xml.dart' show XmlDocument, XmlElement;

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/protocols/xmpp/chat/replies.dart';
import 'package:resonchat/protocols/xmpp/connection/message_confirmation.dart';
import 'package:resonchat/protocols/xmpp/encryption/bounded.dart';
import 'package:resonchat/protocols/xmpp/encryption/control_policy.dart';
import 'package:resonchat/protocols/xmpp/encryption/eme.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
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

typedef _DeviceFingerprints = Map<String, Map<int, String>>;

Map<String, Set<int>> _deviceIds(_DeviceFingerprints devices) => {
  for (final entry in devices.entries) entry.key: entry.value.keys.toSet(),
};

/// One approved recipient set per attempt. Never shared between submissions.
/// The final check reads local trust again without repeating bundle discovery.
final class SendPreparation {
  SendPreparation({this.localOwner, this.expectedScope});

  /// Offline submission uses only saved identities and the last approved
  /// roster. Reconnect always checks a live snapshot before handoff.
  final String? localOwner;
  final String? expectedScope;
  String? _scope;
  String? get scope => _scope;

  Future<void> bindScope(List<Object?> recipients) async {
    final digest = await Sha256().hash(utf8.encode(jsonEncode(recipients)));
    final value = base64UrlEncode(digest.bytes);
    if (expectedScope != null && value != expectedScope) {
      throw const SendKeysUnavailable();
    }
    _scope = value;
  }

  Future<List<String>?> Function(
    EncryptedSend,
    String,
    Track,
    bool,
    _DeviceFingerprints,
  )?
  _validate;

  Future<List<String>?> _take(
    EncryptedSend service,
    String target,
    Track track,
    bool group,
    _DeviceFingerprints devices,
  ) async {
    final validate = _validate;
    _validate = null;
    return validate == null
        ? null
        : await validate(service, target, track, group, devices);
  }
}

/// Resolve recipients, review identities and send on the selected track.
mixin EncryptedSend on OmemoDevices {
  AccountDatabase? get accountDb;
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
    SendPreparation? preparation,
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
        preparation: preparation,
      );
    }

    final reviewed = <String, Map<int, String>>{};
    if (track != Track.none && fingerprintTrust != null) {
      if (await _wireTargets(
            to.toBare().toString(),
            track,
            false,
            onTrustRequired,
            reviewed,
            preparation,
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
          reviewed: fingerprintTrust == null ? null : _deviceIds(reviewed),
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
          reviewed: fingerprintTrust == null ? null : reviewed,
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
        globalTrack: globalDatabase.preferencesDao.globalTrack,
      );

  /// Recipients for a control-event send, using the same capability/trust
  /// resolution as encrypted chat messages. Returns null when resolution
  /// blocks the send.
  Future<List<String>?> controlRecipientsFor(
    String target,
    Track track, {
    required bool group,
  }) async {
    if (fingerprintTrust == null) {
      return group ? await encryptionMembers(target) : [target];
    }
    return _wireTargets(target, track, group, null, {}, null);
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
    final reviewed = <String, Map<int, String>>{};
    if (groupchat) {
      final members = fingerprintTrust == null
          ? await encryptionMembers(target)
          : await _wireTargets(
              target,
              Track.pqOmemo,
              true,
              null,
              reviewed,
              null,
            );
      if (members == null || members.isEmpty) return false;
      recipients = members;
    } else if (self || fingerprintTrust == null) {
      recipients = [target];
    } else {
      final members = await _wireTargets(
        target,
        Track.pqOmemo,
        false,
        null,
        reviewed,
        null,
      );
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
        reviewed: self || fingerprintTrust == null
            ? null
            : _deviceIds(reviewed),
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
    final targets = await encryptionMembers(roomJid);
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

  /// The early composer check and the wire check both use the same rules.
  Future<List<String>?> prepareEncryptedSend(
    String target,
    Track track, {
    required bool group,
    ReviewTrustFn? review,
    bool warmOnly = false,
    SendPreparation? preparation,
  }) => _prepare(target, track, group, review, warmOnly, null, preparation);

  Future<List<String>?> _prepare(
    String target,
    Track track,
    bool group,
    ReviewTrustFn? review,
    bool warmOnly,
    _DeviceFingerprints? wireDevices,
    SendPreparation? preparation,
  ) async {
    preparation?._validate = null;
    preparation?._scope = null;
    final local = preparation?.localOwner != null;
    final replay = preparation?.expectedScope != null;
    final identities = <String, Set<(int, String, String)>>{};
    Set<(int, String, String)> snapshot(Iterable<OmemoIdentity> rows) => {
      for (final row in rows)
        if (row.active) (row.deviceId, row.fingerprint, row.trust),
    };
    final reviewed = wireDevices ?? <String, Map<int, String>>{};
    final own = preparation?.localOwner ?? myJid;
    final trust = fingerprintTrust;
    final db = accountDb;
    final epoch = connectionEpoch;
    final foreground = review != null && !warmOnly;
    if (own == null || trust == null || db == null || track == Track.none) {
      throw const SendKeysUnavailable();
    }
    final consent = SendConsent(db, target, track);
    Future<String?> pin(String owner, String fingerprint) async {
      if (track != Track.pqOmemo) return null;
      final key = await db.devicesDao.pinnedPqIdentity(owner, fingerprint);
      return key == null ? null : base64Encode(key);
    }

    final choices = ReviewChoices();
    late SendReview current;
    late List<String> recipients;
    late Map<String, Object?> revisions;
    void checkDevices() {
      if (epoch != connectionEpoch ||
          revisions.entries.any((e) => deviceRevision(e.key) != e.value)) {
        throw const SendKeysUnavailable();
      }
    }

    Future<SendReview?> inspect({
      bool retry = false,
      String? only,
      SendReview? approved,
    }) async {
      final members = !group
          ? [target]
          : local
          ? await consent.approvedMembers()
          : await encryptionMembers(target);
      if (members.isEmpty || epoch != connectionEpoch) {
        throw const SendKeysUnavailable();
      }
      final memberSet = members.toSet();
      if (approved != null &&
          (approved.members.length != members.length ||
              !memberSet.containsAll(approved.members))) {
        throw const SendKeysUnavailable();
      }
      final owners = {...members, own};
      if (retry && !local) {
        for (final jid in owners) {
          if (only == null || jid == only) {
            invalidateCapabilities(JID.fromString(jid));
          }
        }
      }
      if (approved != null) checkDevices();
      revisions = {for (final jid in owners) jid: deviceRevision(jid)};
      final announced = <String, Set<int>>{};
      final issues = <KeyTarget, KeyIssue>{};
      if (approved != null) {
        // Approval concerns exactly the displayed set. Only explicit refresh
        // can replace it. Trust decisions below are always read afresh.
        announced.addAll(approved.available);
        issues.addAll(approved.issues);
      } else if (local) {
        for (final jid in owners) {
          final rows = await trust.identitiesFor(
            jid,
            omemo2: track == Track.pqOmemo,
          );
          final ids = {
            for (final row in rows)
              if (row.active && row.fingerprint.isNotEmpty && row.deviceId > 0)
                row.deviceId,
          };
          if (jid == own) {
            ids.remove(
              track == Track.pqOmemo
                  ? pqOmemo?.deviceId
                  : await omemo?.getDeviceId(),
            );
          }
          announced[jid] = ids;
          if (jid != own && ids.isEmpty) {
            issues[(jid: jid, device: null)] = KeyIssue.temporary;
          }
        }
      } else {
        if (foreground && !retry) {
          for (final jid in owners) {
            retryKeysForSend(jid, track);
          }
        }
        await forEachBounded(owners, kBundleFetchConcurrency, (
          String jid,
        ) async {
          final result = await prepareDevicesForSend(jid, track);
          announced[jid] = result.ids;
          issues.addAll(result.issues);
        });
      }
      checkDevices();
      if (announced.length != owners.length) throw const SendKeysUnavailable();
      if (warmOnly) {
        recipients = members;
        return null;
      }
      final changes = await trust.identityChanges();
      final stored = <String, List<OmemoIdentity>>{};
      final unavailableDecisions = <KeyTarget, String>{};
      final failedOwners = issues.keys.map((key) => key.jid).toSet();
      for (final jid in owners) {
        if (announced[jid]!.isEmpty && !failedOwners.contains(jid)) continue;
        final rows = stored[jid] = await trust.identitiesFor(
          jid,
          omemo2: track == Track.pqOmemo,
        );
        for (final row in rows) {
          final key = (jid: jid, device: row.deviceId);
          if (row.deviceId == 0 ||
              !changes.containsKey((jid, row.fingerprint)) ||
              (!announced[jid]!.contains(row.deviceId) &&
                  !issues.containsKey(key))) {
            continue;
          }
          if (approved?.available[jid]?.contains(row.deviceId) == true) {
            throw const SendKeysUnavailable();
          }
          issues[key] = KeyIssue.security;
        }
        // A remembered lookup failure cannot authorize skipping a known
        // undecided identity. A decision never makes a failed key available.
        if (failedOwners.contains(jid)) {
          final listIssue = issues[(jid: jid, device: null)];
          for (final row in rows) {
            final key = (jid: jid, device: row.deviceId);
            final issue = issues[key] ?? listIssue;
            if (issue != null &&
                issue != KeyIssue.security &&
                row.active &&
                row.deviceId > 0 &&
                !changes.containsKey((jid, row.fingerprint)) &&
                OmemoTrust.parse(row.trust) == FingerprintTrust.undecided) {
              unavailableDecisions[key] = row.fingerprint;
            }
          }
        }
        if (changes.isNotEmpty) {
          announced[jid] = {
            for (final id in announced[jid]!)
              if (issues[(jid: jid, device: id)] != KeyIssue.security) id,
          };
        }
      }
      final selfChat = !group && target == own && track == Track.pqOmemo;
      final missing = {
        for (final jid in members)
          if (!selfChat && announced[jid]!.isEmpty) jid,
      };
      for (final jid in missing) {
        if (!issues.keys.any((k) => k.jid == jid)) {
          issues[(jid: jid, device: null)] = KeyIssue.missing;
        }
      }
      recipients = members.where((jid) => !missing.contains(jid)).toList();
      final added = group ? await consent.addedMembers(memberSet) : <String>{};
      final bindings = <KeyTarget, (String, String?)>{};
      final tokens = issueTokens(issues, announced);
      if (retry &&
          (tokens.length != current.tokens.length ||
              !current.tokens.containsAll(tokens))) {
        choices.remember = false;
      }
      final remembered = replay
          ? tokens
          : await consent.reconcileIssues(tokens);
      var needsTrust = unavailableDecisions.isNotEmpty;
      reviewed.clear();
      identities.clear();
      for (final entry in announced.entries) {
        final jid = entry.key;
        if (entry.value.isEmpty) continue;
        final rows = stored[jid]!;
        identities[jid] = snapshot(rows);
        final active = rows.where(
          (r) => r.active && entry.value.contains(r.deviceId),
        );
        if (active.length != entry.value.length) {
          invalidateCapabilities(JID.fromString(jid));
          throw const SendKeysUnavailable();
        }
        for (final r in active) {
          final key = (jid: jid, device: r.deviceId);
          final binding = (r.fingerprint, await pin(jid, r.fingerprint));
          if (r.fingerprint.isEmpty ||
              bindings.containsKey(key) ||
              (approved != null && approved.identities[key] != binding)) {
            throw const SendKeysUnavailable();
          }
          bindings[key] = binding;
        }
        final allowed = {
          for (final r in active)
            if (OmemoTrust.parse(r.trust).allowsEncrypt)
              r.deviceId: r.fingerprint,
        };
        reviewed[jid] = allowed;
        if (active.any(
          (r) => OmemoTrust.parse(r.trust) == FingerprintTrust.undecided,
        )) {
          needsTrust = true;
        } else if (jid != own && allowed.isEmpty) {
          // Explicitly distrusted devices are never a fetch failure.
          recipients.remove(jid);
        }
      }
      if (group && !local) {
        final roster = await encryptionMembers(target);
        if (roster.length != members.length || !memberSet.containsAll(roster)) {
          throw const SendKeysUnavailable();
        }
      }
      checkDevices();
      if (approved != null &&
          (!approved.tokens.containsAll(tokens) || needsTrust)) {
        throw const SendKeysUnavailable();
      }
      current = SendReview(
        choices: choices,
        identities: bindings,
        unavailableDecisions: unavailableDecisions,
        track: track,
        members: members,
        group: group,
        added: added,
        keyless: missing,
        issues: issues,
        tokens: tokens,
        available: announced,
        refresh: local ? null : (only) => inspect(retry: true, only: only),
      );
      // A security exclusion is final for this send. Show it only alongside
      // an actual decision, never as a request for acknowledgement.
      final reviewNewMembers =
          approved == null &&
          recipients.any(added.contains) &&
          !await trust.blindTrustEnabled();
      if (retry ||
          needsTrust ||
          reviewNewMembers ||
          (approved == null && !remembered.containsAll(tokens)) ||
          (recipients.isEmpty && tokens.isNotEmpty)) {
        return current;
      }
      return null;
    }

    // Do not open a review before the lookup proves one is needed. Devices
    // and trust state often need a short network round trip even when nothing
    // changed, and a provisional route would only flash and disappear.
    final request = await inspect();
    if (warmOnly) return recipients;
    if (request != null) {
      if (review == null || !await review(request)) return null;
      checkDevices();
      final approved = current;
      if (await inspect(approved: approved) != null) {
        throw const SendKeysUnavailable();
      }
    }
    if (recipients.isEmpty) throw const SendKeysUnavailable();
    if (group && !replay && !local && current.added.isNotEmpty) {
      // An excluded new member has not been approved to receive future messages.
      final accepted = {
        ...recipients,
        for (final e in current.issues.entries)
          if (e.value != KeyIssue.security) e.key.jid,
      };
      if (current.added.any(accepted.contains)) {
        await consent.approve(
          current.members.where(
            (jid) => !current.added.contains(jid) || accepted.contains(jid),
          ),
        );
      }
    }
    checkDevices();
    if (preparation != null) {
      final members = current.members.toSet();
      final approved = List<String>.unmodifiable(recipients);
      final allowed = {
        for (final e in reviewed.entries)
          e.key: Map<int, String>.unmodifiable(e.value),
      };
      final trusted = Map.of(identities);
      final pins = <(String, String), String?>{};
      final scope = <Object?>[target, track.stored, group, own];
      for (final jid in ({...members, own}.toList()..sort())) {
        final devices = <Object?>[jid];
        for (final id in (allowed[jid]?.keys.toList() ?? <int>[])..sort()) {
          final (_, fp, status) = trusted[jid]!.singleWhere((r) => r.$1 == id);
          final pq = current.identities[(jid: jid, device: id)]!.$2;
          pins[(jid, fp)] = pq;
          devices.add([id, fp, status, pq]);
        }
        scope.add(devices);
      }
      await preparation.bindScope(scope);
      checkDevices();
      if (local) return recipients;
      final versions = Map.of(revisions);
      final age = Stopwatch()..start();
      preparation
          ._validate = (service, peer, selected, isGroup, devices) async {
        if (!identical(this, service) ||
            target != peer ||
            track != selected ||
            group != isGroup ||
            own != myJid ||
            epoch != connectionEpoch) {
          return null;
        }
        if (group) {
          final roster = await encryptionMembers(target);
          if (roster.length != members.length || !members.containsAll(roster)) {
            return null;
          }
        }
        final conflicts = await trust.identityChanges();
        for (final entry in allowed.entries) {
          if (entry.value.values.any(
            (fp) => conflicts.containsKey((entry.key, fp)),
          )) {
            return null;
          }
        }
        for (final entry in trusted.entries) {
          final now = snapshot(
            await trust.identitiesFor(
              entry.key,
              omemo2: track == Track.pqOmemo,
            ),
          );
          if (now.length != entry.value.length ||
              !now.containsAll(entry.value)) {
            return null;
          }
        }
        for (final e in pins.entries) {
          if (await pin(e.key.$1, e.key.$2) != e.value) return null;
        }
        if (age.elapsed >= deviceSnapshotLifetime ||
            epoch != connectionEpoch ||
            versions.entries.any((e) => deviceRevision(e.key) != e.value)) {
          return null;
        }
        devices.addAll(allowed);
        return approved;
      };
    }
    return recipients;
  }

  Future<List<String>?> _wireTargets(
    String target,
    Track track,
    bool group,
    ReviewTrustFn? review,
    _DeviceFingerprints reviewed,
    SendPreparation? preparation,
  ) async {
    try {
      if (preparation != null) {
        return await preparation._take(this, target, track, group, reviewed);
      }
      return await _prepare(
        target,
        track,
        group,
        review,
        false,
        reviewed,
        null,
      );
    } on SendKeysUnavailable {
      return null;
    }
  }

  Future<List<String>> encryptionMembers(String room) async => mucCryptoTargets(
    occupants: await roomCryptoMembers(room),
    ourBareJid: myJid,
  );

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
    SendPreparation? preparation,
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

    final reviewed = <String, Map<int, String>>{};
    final targets = fingerprintTrust == null
        ? await encryptionMembers(roomBare.toString())
        : await _wireTargets(
                roomBare.toString(),
                track,
                true,
                onTrustRequired,
                reviewed,
                preparation,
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
        reviewed: fingerprintTrust == null ? null : _deviceIds(reviewed),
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
      reviewed: fingerprintTrust == null ? null : reviewed,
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

  /// Offer PQ if a remote member advertises it. Sending checks trust separately.
  Future<TrackBlocked?> _roomPqBlockReason(List<String> memberJids) async {
    if (!pqOmemoReady) return TrackBlocked.pqOmemoUnavailable;
    final blocked = List<TrackBlocked?>.filled(
      memberJids.length,
      TrackBlocked.unknownPeers,
    );
    await forEachBounded(memberJids.indexed, kBundleFetchConcurrency, (
      entry,
    ) async {
      blocked[entry.$1] = (await resolveDirectTrack(
        JID.fromString(entry.$2),
        Track.pqOmemo,
      )).blocked;
    });
    return blocked.contains(null) ? null : blocked.first;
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
    required _DeviceFingerprints? reviewed,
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
            extensions: reviewed == null
                ? null
                : TypedMap<StanzaHandlerExtension>.fromList([
                    OmemoReviewedDevices(reviewed),
                  ]),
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
    Map<String, Set<int>>? reviewed,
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
      reviewed: reviewed,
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
    required _DeviceFingerprints? reviewed,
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
          if (reviewed != null) OmemoReviewedDevices(reviewed),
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
