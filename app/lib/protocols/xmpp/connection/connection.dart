// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// XMPP connection + baseline messaging (M1) with the A-track OMEMO
// manager attached (M2). All stanza crypto stays inside moxxmpp /
// omemo_dart; this class owns lifecycle and event fan-out.

import 'dart:async';
import 'dart:convert' show jsonDecode, jsonEncode;
import 'dart:math' show min;

import 'package:collection/collection.dart' show ListEquality;
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_dart/omemo_dart.dart' as axolotl;
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart' show XmlDocument, XmlElement;

import 'package:resonchat/account/client_identity.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/domain/profile/status_message.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/local_cache.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/app_version.dart';
import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans_manager.dart';
import 'package:resonchat/protocols/xmpp/chat/replies.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_inbound.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_xml.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/protocols/xmpp/connection/connect_failure.dart';
import 'package:resonchat/protocols/xmpp/connection/message_confirmation.dart';
import 'package:resonchat/protocols/xmpp/connection/reconnect_backoff.dart';
import 'package:resonchat/protocols/xmpp/connection/reconnect_policy.dart';
import 'package:resonchat/protocols/xmpp/connection/socket/xmpp_socket.dart';
import 'package:resonchat/protocols/xmpp/connection/stream_management_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/bounded.dart';
import 'package:resonchat/protocols/xmpp/encryption/capabilities.dart';
import 'package:resonchat/protocols/xmpp/encryption/dual_track_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/eme.dart';
import 'package:resonchat/protocols/xmpp/encryption/negotiation.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/defacto.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/b_track_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_mapper.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/media/http_files.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_create.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_iq.dart';
import 'package:resonchat/protocols/xmpp/muc/room_activity.dart';
import 'package:resonchat/protocols/xmpp/roster/avatar.dart';
import 'package:resonchat/protocols/xmpp/roster/blocked_inbound.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/roster/entity_time.dart';
import 'package:resonchat/protocols/xmpp/roster/presence_privacy.dart';
import 'package:resonchat/protocols/xmpp/roster/presence_store.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard.dart' as app_vcard;
import 'package:resonchat/protocols/xmpp/roster/vcard4.dart';

typedef _AffiliationRoster = ({List<Occupant> members, bool complete});

/// Joined rooms can have a temporarily unavailable disco response.
typedef RoomJoinResult = ({MUCError? error, RoomInformation? info});

/// The server rejected one of our outgoing messages.
class DeliveryFailure {
  const DeliveryFailure({
    required this.stanzaId,
    required this.from,
    required this.reason,
  });

  /// The id we sent with, so the stored row can be found.
  final String stanzaId;

  final JID from;

  /// Human-readable cause, e.g. `auth/forbidden: Access denied by service
  /// policy`.
  final String reason;

  @override
  String toString() => 'DeliveryFailure($stanzaId from $from: $reason)';
}

/// A delivery receipt for a message we sent (XEP-0184).
class DeliveryReceipt {
  const DeliveryReceipt({required this.from, required this.stanzaId});

  final JID from;

  /// The id of the message stanza that was delivered.
  final String stanzaId;
}

/// A chat marker for a message we sent (XEP-0333 displayed = read).
class ReadReceipt {
  const ReadReceipt({required this.from, required this.stanzaId});

  final JID from;
  final String stanzaId;
}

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
  PqBlockReason.noAnnouncedDevices => TrackBlocked.pqUnavailable,
  PqBlockReason.notReady ||
  PqBlockReason.invalidTarget ||
  PqBlockReason.undecidedDevice ||
  PqBlockReason.noTrustedDevice ||
  null => TrackBlocked.pqUnavailable,
};

bool _pqTrustNeedsReview(PqBlockReason? reason) =>
    reason == PqBlockReason.undecidedDevice ||
    reason == PqBlockReason.noTrustedDevice;

/// Classic OMEMO manager that keeps XEP-0449 sticker metadata on the stanza.
///
/// XEP-0384 encrypts the message body only. Sticker metadata is content, and
/// on the PQ track it lives inside the encrypted SCE envelope; on the classic
/// track there is no envelope to carry it, so the marker and file-sharing
/// elements travel beside the encrypted fallback body where the receiving
/// client can still parse them. A plaintext DM sends them the same way.
class _ResonOmemoManager extends OmemoManager {
  _ResonOmemoManager(super.getOmemoManager, super.shouldEncryptStanza);

  @override
  bool shouldEncryptElement(XMLNode element) {
    if (element.tag == 'sticker' &&
        element.attributes['xmlns'] == kStickersNamespace) {
      return false;
    }
    if (element.tag == 'file-sharing' &&
        element.attributes['xmlns'] == kSfsNamespace) {
      return false;
    }
    return super.shouldEncryptElement(element);
  }
}

XmlElement _stickerNodeElement(StickerStanzaNode node) =>
    XmlDocument.parse(stickerStanzaNodeToXml(node).toXml()).rootElement;

List<XMLNode> _stickerNodesXml(List<StickerStanzaNode> nodes) => [
  for (final node in nodes) stickerStanzaNodeToXml(node),
];

class XmppService {
  final _identity = ClientIdentity();
  set shareOsInfo(bool enabled) => _identity.shareOs = enabled;
  bool _shareTimeZone = false, _shareStatus = true;
  Identity get _discoIdentity =>
      Identity(category: 'client', type: xmppClientType, name: _identity.app);
  Future<bool> Function(String)? knownContact;

  Future<void> setShareAppInfo(bool enabled) async {
    if (_identity.shareApp == enabled) return;
    _identity.shareApp = enabled;
    final connection = _connection ?? _pendingConnection;
    if (connection != null) await _updateIdentity(connection);
  }

  Future<void> setShareTimeZone(bool enabled) async {
    if (_shareTimeZone == enabled) return;
    _shareTimeZone = enabled;
    await _setFeatures([entityTimeNamespace], enabled);
  }

  Future<void> setShareStatus(bool enabled) async {
    if (_shareStatus == enabled) return;
    _shareStatus = enabled;
    if (_state == ConnectionStatus.connected) await sendAvailablePresence();
  }

  Future<bool> canShareAppInfo(String bare) async {
    if (!_identity.shareApp || blockedJids.contains(bare)) return false;
    final entry = await accountDb?.rosterEntry(bare);
    return _identity.shareApp &&
        !blockedJids.contains(bare) &&
        (entry?.subscription == 'from' || entry?.subscription == 'both');
  }

  Future<Duration?> contactOffset(String bare) async {
    final connection = _connection;
    if (connection == null || blockedJids.contains(bare)) return null;
    return queryContactOffset(
      bare,
      presence.resources(bare),
      connection.sendStanza,
      active: () => connection == _connection && !blockedJids.contains(bare),
    );
  }

  bool Function()? callsEnabled;
  Future<bool> Function(String, XMLNode)? onJingle;
  JingleManager? get jingle =>
      _connection?.getManagerById<JingleManager>('jingle-audio');
  Future<void> refreshCallFeatures() =>
      _setFeatures(JingleManager.features, callsEnabled?.call() == true);

  Future<void> _updateIdentity(XmppConnection connection) {
    final dm = connection.getManagerById<DiscoManager>(discoManager)!;
    dm.identities[0] = _discoIdentity;
    return _setFeatures(
      [softwareVersionXmlns],
      _identity.shareApp,
      target: connection,
    );
  }

  Future<void> _setFeatures(
    List<String> features,
    bool enabled, {
    XmppConnection? target,
  }) async {
    final connection = target ?? _connection ?? _pendingConnection;
    if (connection == null) return;
    final dm = connection.getManagerById<DiscoManager>(discoManager);
    if (enabled) {
      dm?.addFeatures(features);
    } else {
      dm?.removeFeatures(features);
    }
    await connection
        .getManagerById<EntityCapabilitiesManager>(entityCapabilitiesManager)
        ?.refreshFeatures(node: _identity.capsNode);
    if (_state != ConnectionStatus.connected || connection != _connection) {
      return;
    }
    await sendAvailablePresence();
  }

  XmppService({
    this.deviceStore,
    this.bTrack,
    this.fingerprintTrust,
    this.accountDb,
    this.connectivityManager,
  });

  final Logger _log = Logger('XmppService');

  /// Where our OMEMO device keys are persisted. When null the device is
  /// generated fresh each launch (development fallback only).
  final OmemoDeviceStore? deviceStore;

  /// B-track (PQ-OMEMO) support. Null disables the PQ track entirely and
  /// leaves the app on standard OMEMO.
  final BTrackManager? bTrack;

  /// Per-fingerprint trust (monocles TrustKeys). Null → encrypt to every
  /// reachable device (legacy behaviour).
  final FingerprintTrustStore? fingerprintTrust;

  /// Account database used to persist XEP-0198 Stream Management state.
  final AppDatabase? accountDb;

  /// Network availability.
  ///
  /// The app always passes [ConnectivityPlusConnectivityManager] via
  /// [AccountHub]. Null is only for CLI tools / one-shot registration, which
  /// inject [AlwaysConnectedConnectivityManager] explicitly at the call site
  /// (or accept the null→AlwaysConnected fallback below). Not a production
  /// reconnect path.
  final ConnectivityManager? connectivityManager;

  /// Fired on any inbound socket data (Conversations lastPacketReceived).
  void Function()? onInboundPacket;

  /// Fired when a live stream is lost after login (controller reconnects).
  void Function(XmppConnectFailure? failure)? onStreamLost;

  XmppConnection? _connection;

  /// The socket being negotiated before [connect] returns. Kept so a timeout
  /// or network loss can abort `connection.connect()` instead of waiting for
  /// its own 90 s deadline while holding the controller's connect mutex.
  XmppConnection? _pendingConnection;
  PubSubManager? _pubsub;
  BookmarksManager? _bookmarks;
  axolotl.AxolotlOmemoManager? _omemo;

  /// Fires when XEP-0402 / legacy bookmarks change (fetch, push, publish).
  final _bookmarksChanges = StreamController<void>.broadcast();
  Stream<void> get bookmarksChanges => _bookmarksChanges.stream;

  /// Current bookmark cache (seeded from local DB, then refreshed by PEP).
  List<ConferenceBookmark> get cachedBookmarks =>
      _bookmarks?.bookmarks ?? const [];

  ConferenceBookmark? conferenceBookmark(String roomJid) =>
      _bookmarks?.bookmarkFor(roomJid);

  /// HTTP PUT/GET + aesgcm on top of registered [HttpFileUploadManager].
  late final HttpFileService httpFiles = HttpFileService(() => _connection);

  /// In-flight device initialisation, shared by racing callers.
  Future<axolotl.AxolotlOmemoManager>? _omemoInit;
  OmemoManager? _moxxOmemo;
  CarbonsManager? _carbons;
  StreamSubscription<XmppEvent>? _eventsSub;
  final _inbound = StreamController<InboundMessage>.broadcast();
  final _deliveryReceipts = StreamController<DeliveryReceipt>.broadcast();
  final _readReceipts = StreamController<ReadReceipt>.broadcast();
  final typing = TypingTracker(const Duration(seconds: 12));

  /// Contact presence (RFC 6121), aggregated per bare JID.
  final presence = PresenceStore();
  final _presenceChanges = StreamController<void>.broadcast();
  Stream<void> get presenceChanges => _presenceChanges.stream;

  /// Our advertised availability (RFC 6121 `<show/>`).
  PresenceShow _ownShow = PresenceShow.chat;
  PresenceShow get ownShow => _ownShow;

  /// Our presence status message (RFC 6121 `<status/>`, monocles status).
  String _ownStatus = '';
  String get ownStatus => _ownStatus;

  /// Send XEP-0184 `<received/>` when a peer requests delivery confirmation.
  bool sendDeliveryReceipts = true;

  /// Send XEP-0333 `<displayed/>` (and advertise `<markable/>` on outbound).
  bool sendReadReceipts = true;

  /// Conversations `chat_states` — send XEP-0085 typing notifications.
  bool sendTypingNotifications = true;

  /// Receipt requests deferred while a MAM catch-up is in flight
  /// (Conversations MessageArchiveManager.processPostponed).
  final _pendingReceiptRequests = <({JID to, String id})>[];

  /// True while [catchUpHistory] is paging; live receipts go out immediately,
  /// archived ones are queued until the catch-up finishes.
  bool _mamCatchingUp = false;

  /// Fires when a PEP node we care about changes, so cached capabilities
  /// can be dropped instead of waiting out the TTL.
  final _capabilityChanges = StreamController<JID>.broadcast();
  Stream<JID> get capabilityChanges => _capabilityChanges.stream;

  /// MUC invitations (XEP-0045 mediated and XEP-0249 direct).
  ///
  /// Stable across reconnects. The stanza managers are recreated with each
  /// socket; they only emit [MucInvitationReceivedEvent].
  final _roomInvites = StreamController<MucInvitation>.broadcast();
  Stream<MucInvitation> get roomInvites => _roomInvites.stream;

  /// Full JID (`room/nick`) whose XEP-0153 photo hash just changed.
  ///
  /// Occupant avatars wait for this: a fetch issued before presence arrives
  /// has no hash to check the vCard against, and must run again once the
  /// occupant advertises one.
  final _vcardAvatarUpdates = StreamController<String>.broadcast();
  Stream<String> get vcardAvatarUpdates => _vcardAvatarUpdates.stream;

  ConnectionStatus _state = ConnectionStatus.disconnected;

  /// A socket write/close that never completes must not hold the controller's
  /// connect mutex forever.
  static const Duration _socketCloseTimeout = Duration(seconds: 5);

  bool _livenessProbeRunning = false;
  bool _streamReadyHandled = false;
  bool _lastStreamResumed = false;

  /// Increments on every connect / explicit disconnect. Asynchronous
  /// post-login work captures it so a result from a dead connection cannot
  /// overwrite the managers of a newer one.
  int _connectionEpoch = 0;
  int get connectionEpoch => _connectionEpoch;

  /// Completes once the post-login bundle (carbons / MAM disco / PEP) has
  /// finished or timed out. Login itself never waits on it.
  Completer<void>? _streamReady;
  bool _streamLossReported = false;

  Future<bool> _shouldEncrypt(JID to) async {
    final caps = await _capabilities?.forChat(to);
    if (caps == null || !caps.reliable) return false;
    return caps.mode != EncMode.none;
  }

  /// Capabilities for [to], or null when they could not be established.
  Future<ChatCapabilities?> capabilitiesFor(
    JID to, {
    Track? requiredTrack,
  }) async {
    final caps = _capabilities;
    if (caps == null) return null;
    try {
      return await caps.forChat(to, requiredTrack: requiredTrack);
    } catch (e) {
      // A capability lookup that throws is indistinguishable, for our
      // purposes, from one that found nothing. Letting it escape would take
      // the send button down with it.
      _log.warning('capability lookup for $to failed: $e');
      return null;
    }
  }

  /// A PQ send needs only the OMEMO2 list. The combined capability snapshot may
  /// still be probing classic bundles for every old device on the account.
  Future<TrackResolution> resolveDirectTrack(JID to, Track requested) async {
    if (requested == Track.pq) {
      try {
        final list = await _capabilities?.pqSnapshotFor(to);
        return resolvePqTrack(
          list != null && list.reliable ? list.devices : null,
        );
      } catch (e) {
        _log.warning('PQ device list lookup failed', e);
        return resolvePqTrack(null);
      }
    }
    return resolveTrack(
      requested: requested,
      capabilities: requested == Track.none
          ? null
          : await capabilitiesFor(to, requiredTrack: requested),
    );
  }

  /// Allocates a locally-unique origin-id before the row is inserted
  /// (Conversations creates the message UUID first, then sends).
  String allocateStanzaId() => const Uuid().v4();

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

    /// XEP-0449 sticker shape: marker + file-sharing travel with the body on
    /// the chosen track instead of an ordinary attachment.
    StickerSendShape? sticker,

    /// XEP-0447 descriptions for ordinary attachments. PQ OMEMO2 places these
    /// inside the SCE envelope; classic OMEMO intentionally does not expose
    /// the metadata on the wire.
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],

    /// Opens the trust screen when PQ discovers a key that needs a decision.
    /// A true result permits one retry on the same track.
    Future<bool> Function()? onTrustRequired,
  }) async {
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

    // Plaintext has no capability question: nothing is encrypted, so there is
    // no device list to read. Probing PEP here made a send wait on the network
    // even when the user had explicitly chosen the clear, and a lookup stuck
    // on a dying connection could keep it waiting indefinitely.
    if (track == Track.standard) {
      // Classic OMEMO keeps its existing capability gate. PQ is different:
      // monocles starts encryption and lets the OMEMO2 manager discover the
      // recipient devices while preparing the stanza. A missing or unreadable
      // PQ list must be reported by that real send attempt, not converted into
      // a preflight refusal.
      final resolution = await resolveDirectTrack(to, track);
      if (!resolution.canSend) {
        _log.info(
          'refusing to send to $to on ${track.stored}: '
          '${resolution.blocked?.name}',
        );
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
      case Track.pq:
        var result = await _sendPqMessage(
          to,
          actualBody,
          requestReceipt: requestReceipt,
          replyTo: replyTo,
          quoteBody: quoteBody,
          replyFallback: fallback,
          threadId: threadId,
          threadParent: threadParent,
          correctionId: correctionId,
          originId: originId,
          stickerNodes: stickerNodes,
          fileSharingNodes: fileSharingNodes,
        );
        if (result.stanzaId == null &&
            onTrustRequired != null &&
            _pqTrustNeedsReview(result.blocked) &&
            await onTrustRequired()) {
          result = await _sendPqMessage(
            to,
            actualBody,
            requestReceipt: requestReceipt,
            replyTo: replyTo,
            quoteBody: quoteBody,
            replyFallback: fallback,
            threadId: threadId,
            threadParent: threadParent,
            correctionId: correctionId,
            originId: originId,
            stickerNodes: stickerNodes,
            fileSharingNodes: fileSharingNodes,
          );
        }
        stanzaId = result.stanzaId;
        pqBlockReason = result.blocked;
      case Track.standard:
        stanzaId = await sendOmemoMessage(
          to,
          actualBody,
          requestReceipt: requestReceipt,
          replyTo: replyTo,
          quoteBody: quoteBody,
          replyFallback: fallback,
          threadId: threadId,
          threadParent: threadParent,
          correctionId: correctionId,
          originId: originId,
          stickerNodes: stickerNodes,
        );
      case Track.none:
        stanzaId = await sendUnencryptedMessage(
          to,
          actualBody,
          requestReceipt: requestReceipt,
          replyTo: replyTo,
          quoteBody: quoteBody,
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
          Track.pq => _trackBlockedForPq(pqBlockReason),
          Track.standard => TrackBlocked.standardUnavailable,
          Track.none => TrackBlocked.unreachableDevices,
        },
      );
    }
    return SendOutcome(stanzaId: stanzaId, track: track);
  }

  /// Sends a reaction broadcast (XEP-0444).
  ///
  /// Built here rather than through MessageManager, for two reasons that both
  /// come from reactions being metadata rather than content:
  ///
  ///   * `shouldEncrypt: false`. An OMEMO-wrapped reaction is invisible to
  ///     every client that is not this one — including the sender's own other
  ///     devices, and Conversations and Signal. A reaction nobody else can see
  ///     is not a reaction.
  ///   * The stanza id is minted locally rather than derived from a body. The
  ///     server may echo it back, and echoing a message with a body would show
  ///     an empty bubble in the recipient's history.
  ///
  /// [emojis] is the reactor's complete set. Passing an empty list is how a
  /// reaction is withdrawn, which is why this never merges with what is stored.
  Future<bool> setReactions(
    JID to, {
    required String targetId,
    required List<String> emojis,
  }) async {
    final connection = _connection;
    if (connection == null) return false;
    try {
      await connection.sendStanza(
        StanzaDetails(
          Stanza.message(
            to: to.toString(),
            id: allocateStanzaId(),
            type: 'chat',
            children: [MessageReactionsData(targetId, emojis).toXML()],
          ),
          awaitable: false,
          shouldEncrypt: false,
        ),
      );
      return true;
    } catch (e) {
      _log.warning('could not send reaction to $to: $e');
      return false;
    }
  }

  /// Retracts a message for everyone (XEP-0424).
  ///
  /// Sent in the clear. The fallback body is for clients that do not
  /// understand retraction; a supporting client must not show it.
  ///
  /// [groupchat] selects `type='groupchat'` and expects [targetId] to be the
  /// room's stanza-id. A 1:1 retraction uses the message `id`.
  ///
  /// Built here rather than through MessageManager for the same reason as
  /// reactions: it must not be wrapped by the A track, and its stanza id is
  /// minted locally so an echoed retraction cannot land in the transcript as an
  /// empty bubble.
  Future<bool> retractMessage(
    JID to, {
    required String targetId,
    bool groupchat = false,
  }) async {
    final connection = _connection;
    if (connection == null || targetId.isEmpty) return false;
    try {
      await connection.sendStanza(
        StanzaDetails(
          Stanza.message(
            to: to.toString(),
            id: allocateStanzaId(),
            type: groupchat ? 'groupchat' : 'chat',
            children: messageRetractionNodes(targetId),
          ),
          awaitable: false,
          shouldEncrypt: false,
        ),
      );
      return true;
    } catch (e) {
      _log.warning('could not retract $targetId for $to: $e');
      return false;
    }
  }

  /// Asks [room] to retract someone else's message (XEP-0425).
  ///
  /// [stanzaId] is the room's stanza-id. The room applies it and broadcasts
  /// the retraction; this returns true only when the IQ result is `result`.
  Future<bool> moderateMessage(JID room, {required String stanzaId}) async {
    final manager = _connection?.getManagerById<MessageModerationManager>(
      messageModerationManager,
    );
    if (manager == null || stanzaId.isEmpty) return false;
    try {
      return await manager.moderate(room: room.toBare(), stanzaId: stanzaId);
    } catch (e) {
      _log.warning('could not moderate $stanzaId in $room: $e');
      return false;
    }
  }

  /// Fetches PEP bookmarks (XEP-0402, else legacy conversion).
  Future<List<ConferenceBookmark>> fetchBookmarks() async {
    final bm = _bookmarks;
    if (bm == null) return const [];
    // Login awaits the database update before joining rooms.
    final result = await bm.fetch(notify: false);
    if (result.isType<PubSubError>()) {
      _log.info('fetchBookmarks failed: ${result.get<PubSubError>()}');
      return bm.bookmarks;
    }
    return result.get<List<ConferenceBookmark>>();
  }

  /// Publishes / updates one conference bookmark (autojoin by default).
  Future<bool> publishConferenceBookmark({
    required String roomJid,
    String? name,
    String? nick,
    bool autoJoin = true,
  }) async {
    final bm = _bookmarks;
    if (bm == null) return false;
    final existing =
        bm.bookmarkFor(roomJid) ?? ConferenceBookmark(jid: roomJid);
    final result = await bm.publish(
      existing.copyWith(name: name, nick: nick, autoJoin: autoJoin),
    );
    if (result.isType<PubSubError>()) {
      _log.info('publishBookmark failed: ${result.get<PubSubError>()}');
      return false;
    }
    return true;
  }

  /// Removes a conference bookmark.
  Future<bool> retractConferenceBookmark(String roomJid) async {
    final bm = _bookmarks;
    if (bm == null) return false;
    final result = await bm.retract(roomJid);
    if (result.isType<PubSubError>()) {
      _log.info('retractBookmark failed: ${result.get<PubSubError>()}');
      return false;
    }
    return true;
  }

  /// Disco#info features for a room (Conversations fetch after join).
  ///
  /// Used to decide [isPrivateAndNonAnonymous] — only then may OMEMO run.
  /// Also caches `muc#roominfo_changesubject` / `muc#roomconfig_changesubject`
  /// for [roomSelfCapabilities].
  Future<List<String>> queryRoomFeatures(String roomJid) async {
    final info = await queryRoomInformation(roomJid);
    if (info == null) return const [];
    return List<String>.from(info.features);
  }

  /// Full disco#info for a room, or null when the query fails.
  ///
  /// [RoomInformation.name] is the conference identity name — what the UI
  /// should show instead of the bare JID / localpart.
  Future<RoomInformation?> queryRoomInformation(String roomJid) {
    final manager = muc;
    if (manager == null) return Future.value();
    final bare = JID.fromString(roomJid).toBare().toString();
    final key = _roomKey(bare);
    return _roomInfoRequests.putIfAbsent(key, () {
      late final Future<RoomInformation?> request;
      request = _discoverRoom(manager, bare).then((info) {
        // A presence change or owner form submission invalidates earlier IQs.
        if (!identical(_roomInfoRequests[key], request)) return null;
        _roomInfoRequests.remove(key);
        if (info == null || manager != muc) return null;
        _cacheRoomPolicy(bare, info);
        return info;
      });
      return request;
    });
  }

  Future<RoomInformation?> _discoverRoom(
    MUCManager manager,
    String bare,
  ) async {
    try {
      final result = await manager
          .queryRoomInformation(JID.fromString(bare))
          .timeout(connectDiscoTimeout);
      return result.isType<RoomInformation>()
          ? result.get<RoomInformation>()
          : null;
    } catch (e) {
      _log.info('Room discovery failed', e);
      return null;
    }
  }

  /// Opening a bookmark may race login. Only query as an occupant, and let
  /// an in-flight join supply its own post-presence response.
  Future<RoomInformation?> joinedRoomInformation(String roomJid) async {
    final key = _roomKey(roomJid);
    final epoch = _connectionEpoch;
    final state = await groupChatState(roomJid);
    if (epoch != _connectionEpoch) return null;
    final pending = _mucJoinsInFlight[key];
    if (pending != null) return (await pending).info;
    if (state?.joined != true) return null;
    return queryRoomInformation(roomJid);
  }

  /// True when disco#info says [jid] is a MUC / conference entity.
  ///
  /// Conversations never adds those addresses as roster contacts
  /// (`findOrCreateConversation(..., muc=true)`). Used before `addToRoster`.
  Future<bool> discoSuggestsMuc(String jid) async {
    final dm = disco;
    if (dm == null) return false;
    final bare = JID.fromString(jid).toBare();
    try {
      final result = await dm.discoInfoQuery(bare, shouldCache: false);
      if (!result.isType<DiscoInfo>()) return false;
      final info = result.get<DiscoInfo>();
      for (final identity in info.identities) {
        if (identity.category == 'conference') return true;
      }
      return info.features.contains(mucXmlns);
    } catch (_) {
      return false;
    }
  }

  /// XEP-0077 password change. The caller stores the new password and reconnects.
  Future<bool> changePassword(String password) async {
    final manager = _connection?.getManagerById<InBandRegistrationManager>(
      inBandRegistrationManager,
    );
    if (manager == null) return false;
    final result = await manager.setPassword(password);
    return result.isType<bool>() && result.get<bool>();
  }

  /// XEP-0077 `<remove/>`. Local account data stays until the caller deletes it.
  Future<bool> unregisterAccount() async {
    final manager = _connection?.getManagerById<InBandRegistrationManager>(
      inBandRegistrationManager,
    );
    if (manager == null) return false;
    final result = await manager.unregister();
    return result.isType<bool>() && result.get<bool>();
  }

  /// Removes [jid] from the roster (Conversations `deleteContactOnServer`).
  ///
  /// The chat transcript is left in place. [RosterRemovalResult.itemNotFound]
  /// counts as success: the contact is already gone.
  Future<bool> removeContact(String jid) async {
    final roster = _connection?.getManagerById<RosterManager>(rosterManager);
    if (roster == null) return false;
    final bare = JID.fromString(jid).toBare().toString();
    final result = await roster.removeFromRoster(bare);
    return result == RosterRemovalResult.okay ||
        result == RosterRemovalResult.itemNotFound;
  }

  /// Drops [jid] from the roster if present (rooms are not contacts).
  Future<void> removeFromRosterIfPresent(String jid) async {
    final roster = _connection?.getManagerById<RosterManager>(rosterManager);
    if (roster == null) return;
    final bare = JID.fromString(jid).toBare().toString();
    try {
      await roster.removeFromRoster(bare);
    } catch (e) {
      _log.fine('removeFromRoster $bare: $e');
    }
  }

  /// True when we are a moderator in [roomJid] and the room advertises
  /// XEP-0425, so we can retract other people's messages.
  Future<bool> canModerate(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final state = await groupChatState(bare);
    if (state == null || !state.joined) return false;
    if (state.role != Role.moderator) return false;
    return _roomModeration[bare] ?? false;
  }

  /// Snapshot of what the self occupant may do in [roomJid].
  Future<RoomSelfCapabilities> roomSelfCapabilities(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    return _roomCapabilities(bare, await groupChatState(bare));
  }

  RoomSelfCapabilities _roomCapabilities(String bare, RoomState? state) {
    final affiliation = state?.affiliation?.value ?? 'none';
    final role = state?.role?.value ?? 'none';
    final joined = state?.joined ?? false;
    final membersOnly = _membersOnly[bare];
    final allowInvites = _allowInvites[bare] ?? false;
    return RoomSelfCapabilities(
      affiliation: affiliation,
      role: role,
      joined: joined,
      privateNonAnonymous: _privateNonAnonymous[bare] ?? false,
      allowPm: allowPrivateMessages(
        allowPmRaw: _allowPmRaw[bare],
        selfRole: role,
      ),
      canInvite: canInviteToRoom(
        joined: joined,
        membersOnly: membersOnly,
        allowInvites: allowInvites,
        selfRole: role,
      ),
      canChangeSubject:
          joined &&
          (state?.role == Role.moderator ||
              (_participantsCanChangeSubject[bare] ?? false)),
    );
  }

  /// Conversations `MultiUserChatManager.setSubject`.
  Future<void> setGroupChatSubject(String roomJid, String subject) async {
    final manager = muc;
    if (manager == null) return;
    await manager.setSubject(JID.fromString(roomJid).toBare(), subject);
  }

  final _cards = SessionCache<String, app_vcard.VCard?>();

  /// Loads both public card formats independently. A missing PEP node or a
  /// server without vCard-temp support must not hide the other card.
  Future<app_vcard.VCard?> fetchVCard(JID jid) async {
    final bare = jid.toBare();
    if (blockedJids.contains(bare.toString())) return null;
    return _cards.read(bare.toString(), () => _loadVCard(bare));
  }

  Future<app_vcard.VCard?> _loadVCard(JID bare) async {
    Future<app_vcard.VCard?> legacy() async {
      try {
        final node = await vcard
            ?.requestVCardNode(bare)
            .timeout(const Duration(seconds: 8));
        return node == null ? null : app_vcard.parseVCardResponse(node.toXml());
      } catch (_) {
        return null;
      }
    }

    final fallback = legacy();
    final manager = pubsub;
    if (manager != null) {
      try {
        final card = await manager
            .fetchVCard4(bare)
            .timeout(const Duration(seconds: 8));
        if (card != null) return mergeVCard4(card, await fallback);
      } catch (_) {
        // Private or unsupported PEP nodes are common.
      }
    }
    return fallback;
  }

  /// Publish XEP-0172 nick (Conversations `publishDisplayName`).
  Future<bool> publishDisplayName(String name) async {
    final manager = nick;
    if (manager == null) return false;
    final result = await manager.publish(name);
    return result.isType<bool>() && result.get<bool>();
  }

  Future<bool> publishAccountAvatar(AvatarData photo) async {
    final manager = avatarManager;
    return manager != null && await publishOwnAvatar(manager, photo);
  }

  /// MUC room avatar via vCard PHOTO (Conversations `publishMucAvatar`).
  /// Owner-only on the server; callers must gate with [RoomSelfCapabilities.canConfigureRoom].
  Future<bool> publishMucAvatar(String roomJid, AvatarData prepared) async {
    final manager = vcard;
    if (manager == null) return false;
    final result = await manager.publishPhoto(
      JID.fromString(roomJid).toBare(),
      prepared.mimeType,
      prepared.bytes,
    );
    return result.isType<bool>() && result.get<bool>();
  }

  /// Owner-only room name (`muc#roomconfig_roomname`), Conversations
  /// `ConferenceDetailsActivity.onMucInfoUpdated`.
  Future<bool> setRoomName(String roomJid, String name) async {
    return applyRoomConfigOptions(roomJid, {
      'muc#roomconfig_persistentroom': true,
      'muc#roomconfig_roomname': name.trim(),
    });
  }

  /// Owner-only room description (`muc#roomconfig_roomdesc`, XEP-0045).
  Future<bool> setRoomDescription(String roomJid, String description) async {
    return applyRoomConfigOptions(roomJid, {
      'muc#roomconfig_persistentroom': true,
      'muc#roomconfig_roomdesc': description.trim(),
    });
  }

  /// Merge [options] into the room owner config form and submit
  /// (Conversations `MultiUserChatManager.pushConfiguration`).
  Future<bool> applyRoomConfigOptions(
    String roomJid,
    Map<String, Object> options,
  ) async {
    final form = await fetchRoomConfigForm(roomJid);
    if (form == null) return false;
    final fields = <DataFormField>[];
    var applied = false;
    for (final f in form.fields) {
      final key = f.varAttr;
      if (key == null || f.type == 'fixed') continue;
      if (options.containsKey(key)) {
        applied = true;
        fields.add(
          DataFormField(
            varAttr: f.varAttr,
            type: f.type,
            label: f.label,
            description: f.description,
            isRequired: f.isRequired,
            values: [roomConfigFormValue(options[key]!)],
            options: f.options,
          ),
        );
      } else {
        fields.add(f);
      }
    }
    if (!applied) return false;
    return submitRoomConfigForm(
      roomJid,
      DataForm(
        type: 'submit',
        title: form.title,
        instructions: form.instructions,
        fields: fields,
        reported: form.reported,
        items: form.items,
      ),
    );
  }

  /// First MUC host from disco (Conversations `getMucService`).
  Future<String?> discoverMucServiceHost() async {
    final dm = disco;
    if (dm == null) return null;
    var services = dm.mucServices;
    if (services.isEmpty) {
      await dm.performDiscoSweep();
      services = dm.mucServices;
    }
    if (services.isNotEmpty) {
      return services.first.toBare().toString();
    }
    // Fallback conference.<domain> when disco lists none.
    final bare = myJid;
    if (bare == null) return null;
    final at = bare.indexOf('@');
    if (at < 0 || at >= bare.length - 1) return null;
    return 'conference.${bare.substring(at + 1)}';
  }

  /// Conversations `createPrivateGroupChat`: join new room → private config →
  /// invite [inviteeJids].
  Future<CreateRoomResult> createPrivateGroupChat({
    String? name,
    List<String> inviteeJids = const [],
    String? nick,
  }) async {
    final service = await discoverMucServiceHost();
    if (service == null) {
      return const CreateRoomResult.fail('no_muc_service');
    }
    final roomJid = '${pronounceableRoomLocalpart()}@$service';
    return _createAndConfigureRoom(
      roomJid: roomJid,
      nick: nick,
      name: name,
      options: defaultGroupChatConfiguration(name: name),
      inviteeJids: inviteeJids,
    );
  }

  /// Conversations `createPublicChannel`.
  Future<CreateRoomResult> createPublicChannel({
    required String roomJid,
    String? name,
    String? nick,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    if (!bare.contains('@') || bare.endsWith('@')) {
      return const CreateRoomResult.fail('invalid_jid');
    }
    return _createAndConfigureRoom(
      roomJid: bare,
      nick: nick,
      name: name,
      options: defaultChannelConfiguration(name: name),
    );
  }

  Future<CreateRoomResult> _createAndConfigureRoom({
    required String roomJid,
    required Map<String, Object> options,
    String? name,
    String? nick,
    List<String> inviteeJids = const [],
  }) async {
    final joinNick = (nick ?? _defaultMucNick()).trim();
    if (joinNick.isEmpty) {
      return const CreateRoomResult.fail('no_nick');
    }
    // A user-supplied channel address may already name a private group.
    if (_mucJoinsInFlight.containsKey(_roomKey(roomJid)) ||
        (await groupChatState(roomJid))?.joined == true) {
      return const CreateRoomResult.fail('invalid_jid');
    }
    final joinErr = (await joinGroupChat(
      roomJid,
      joinNick,
      creating: true,
    )).error;
    if (joinErr != null) {
      return CreateRoomResult.fail(joinErr);
    }
    if ((await groupChatState(roomJid))?.created != true) {
      await leaveGroupChat(roomJid);
      return const CreateRoomResult.fail('invalid_jid');
    }
    final group = options['muc#roomconfig_membersonly'] == true;
    var configured = false;
    Object? failure;
    try {
      configured = await applyRoomConfigOptions(roomJid, options);
      if (!configured || !await _verifyCreatedRoom(roomJid, group: group)) {
        failure = 'room_configuration_failed';
      }
    } catch (error) {
      failure = error;
    }
    if (failure != null) {
      if (!configured) await cancelRoomConfigForm(roomJid);
      await leaveGroupChat(roomJid);
      return CreateRoomResult.fail(failure);
    }
    final inviteFailure = await inviteRoomMembers(
      inviteeJids,
      (jid) => inviteToRoom(roomJid, jid),
    );
    unawaited(refreshRoomMembership(roomJid, force: false));
    return CreateRoomResult.ok(
      inviteFailure: inviteFailure,
      roomJid: roomJid,
      nick: joinNick,
      title: (name != null && name.trim().isNotEmpty) ? name.trim() : roomJid,
      privateNonAnonymous: group,
    );
  }

  Future<bool> _verifyCreatedRoom(String jid, {required bool group}) async {
    final features = await queryRoomFeatures(jid);
    if (features.contains('muc_fullyanonymous')) return false;
    if (group) {
      if (!isUnlistedPrivateGroup(features) ||
          features.contains('muc_semianonymous')) {
        return false;
      }
      if (features.contains('muc_hidden')) return true;
    } else {
      if (!features.contains('muc_open') ||
          !features.contains('muc_semianonymous') ||
          features.contains('muc_nonanonymous') ||
          features.contains('muc_membersonly') ||
          features.contains('muc_hidden')) {
        return false;
      }
      if (features.contains('muc_public')) return true;
    }
    // Some services omit directory visibility from disco. Confirm it before
    // inviting anyone instead of treating a missing flag as private.
    final form = await fetchRoomConfigForm(jid);
    final value = form
        ?.getFieldByVar('muc#roomconfig_publicroom')
        ?.values
        .firstOrNull;
    return group
        ? value == '0' || value == 'false'
        : value == '1' || value == 'true';
  }

  String _defaultMucNick() {
    final bare = myJid;
    if (bare == null) return '';
    final at = bare.indexOf('@');
    return at > 0 ? bare.substring(0, at) : bare;
  }

  // A refusal is actionable for interactive operations. Background roster
  // refreshes handle partial failures separately.
  Future<XMLNode?> _roomRequest(StanzaDetails request) async {
    final current = connection;
    if (current == null) throw RoomNotJoinedError();
    final reply = await current
        .sendStanza(request)
        .timeout(const Duration(seconds: 20));
    if (current != connection) throw RoomNotJoinedError();
    if (reply?.attributes['type'] == 'error') {
      throw MUCRequestException.fromStanza(reply!);
    }
    return reply?.attributes['type'] == 'result' ? reply : null;
  }

  Future<bool> destroyRoom(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    if (await _roomRequest(mucRequest(bare, mucOwnerDestroyQuery())) == null) {
      return false;
    }
    await leaveGroupChat(bare);
    return true;
  }

  Future<DataForm?> fetchRoomConfigForm(String roomJid, {String? lang}) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final result = await _roomRequest(
      mucRequest(bare, mucOwnerGetQuery(), read: true, language: lang),
    );
    return result == null ? null : parseMucOwnerConfigForm(result);
  }

  Future<bool> submitRoomConfigForm(String roomJid, DataForm form) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    if (await _roomRequest(mucRequest(bare, mucOwnerSubmitQuery(form))) ==
        null) {
      return false;
    }
    _roomInfoRequests.remove(_roomKey(bare));
    return true;
  }

  /// Cancel an in-progress room configuration session.
  Future<void> cancelRoomConfigForm(String roomJid) async {
    final connection = _connection;
    if (connection == null) return;
    final bare = JID.fromString(roomJid).toBare().toString();
    try {
      await connection.sendStanza(mucRequest(bare, mucOwnerCancelQuery()));
    } catch (e) {
      _log.warning('cancelRoomConfigForm $bare: $e');
    }
  }

  /// Gajim kick: set role to `none` (does not ban).
  Future<bool> kickOccupant(String roomJid, Occupant occupant) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    if (!canKickOccupant(
      selfRole: caps.role,
      selfAffiliation: caps.affiliation,
      target: occupant,
    )) {
      return false;
    }
    if (occupant.nick.isEmpty) return false;
    return setRoomRole(bare, occupant.nick, 'none');
  }

  /// Gajim ban: set affiliation to `outcast` (needs a real bare JID).
  Future<bool> banOccupant(
    String roomJid,
    Occupant occupant, {
    String? reason,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    final real = occupant.realJid;
    if (real == null || real.isEmpty) return false;
    if (!canChangeOccupantAffiliation(
      selfAffiliation: caps.affiliation,
      target: occupant,
      toAffiliation: 'outcast',
    )) {
      return false;
    }
    return setRoomAffiliation(bare, real, 'outcast', reason: reason);
  }

  /// Grant (`participant`) or revoke (`visitor`) voice — Gajim mod menu.
  Future<bool> setOccupantVoice(
    String roomJid,
    Occupant occupant, {
    required bool grant,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    if (!canChangeOccupantRole(
      selfRole: caps.role,
      selfAffiliation: caps.affiliation,
      target: occupant,
    )) {
      return false;
    }
    if (occupant.nick.isEmpty || !occupant.isOnline) return false;
    return setRoomRole(bare, occupant.nick, grant ? 'participant' : 'visitor');
  }

  /// Change affiliation (Make Owner / Admin / Member / Revoke Member).
  Future<bool> setOccupantAffiliation(
    String roomJid,
    Occupant occupant,
    String affiliation,
  ) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    final real = occupant.realJid;
    if (real == null || real.isEmpty) return false;
    if (!canChangeOccupantAffiliation(
      selfAffiliation: caps.affiliation,
      target: occupant,
      toAffiliation: affiliation,
    )) {
      return false;
    }
    return setRoomAffiliation(bare, real, affiliation);
  }

  /// Conversations `MultiUserChatManager.invite` (mediated invite).
  Future<bool> inviteToRoom(String roomJid, String inviteeBareJid) async {
    final connection = _connection;
    if (connection == null) return false;
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    if (!caps.canInvite) throw MUCRequestException('forbidden');
    final invitee = JID.fromString(inviteeBareJid).toBare().toString();
    // Ordinary members can send mediated invitations when allowed, but
    // only admins and owners may grant membership themselves.
    if ((_membersOnly[bare] ?? false) &&
        (caps.affiliation == 'admin' || caps.affiliation == 'owner')) {
      if (!await setRoomAffiliation(bare, invitee, 'member')) return false;
    }
    final manager = muc;
    if (manager == null) return false;
    try {
      await manager.invite(JID.fromString(bare), JID.fromString(invitee));
      return true;
    } catch (e) {
      _log.warning('invite to $bare failed: $e');
      return false;
    }
  }

  /// `muc#admin` set affiliation (Conversations `setAffiliation`).
  Future<bool> setRoomAffiliation(
    String roomJid,
    String userBareJid,
    String affiliation, {
    String? reason,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final user = JID.fromString(userBareJid).toBare().toString();
    final result = await _roomRequest(
      mucRequest(
        bare,
        mucAdminSetAffiliationQuery(
          userBareJid: user,
          affiliation: affiliation,
          reason: reason,
        ),
      ),
    );
    if (result == null) return false;
    _clearRoomAffiliations(bare);
    unawaited(refreshRoomMembership(bare));
    return true;
  }

  /// Gajim Outcasts: `muc#admin` get affiliation=outcast (on demand).
  Future<List<Occupant>> fetchRoomOutcasts(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    if (!caps.canManageOutcasts) throw MUCRequestException('forbidden');
    return await _queryMucAffiliation(bare, 'outcast') ?? const [];
  }

  /// Ban [userBareJid] without requiring a live occupant (manual add).
  Future<bool> banJid(
    String roomJid,
    String userBareJid, {
    String? reason,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    if (!caps.canManageOutcasts) return false;
    return setRoomAffiliation(bare, userBareJid, 'outcast', reason: reason);
  }

  /// Unban: affiliation → `none` (Gajim remove from outcast list).
  Future<bool> unbanJid(String roomJid, String userBareJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await roomSelfCapabilities(bare);
    if (!caps.canManageOutcasts) return false;
    return setRoomAffiliation(bare, userBareJid, 'none');
  }

  /// `muc#admin` set role (Conversations `setRole`).
  Future<bool> setRoomRole(String roomJid, String nick, String role) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    return await _roomRequest(
          mucRequest(bare, mucAdminSetRoleQuery(nick: nick, role: role)),
        ) !=
        null;
  }

  void _cacheRoomPolicy(String bare, RoomInformation info) {
    final key = bare.toLowerCase();
    _roomMam[key] = info.features.contains(mamXmlns);
    _roomStableIds[key] = info.features.contains(stableIdXmlns);
    _membersOnly[bare] = info.features.contains('muc_membersonly');
    final encryptable = isPrivateAndNonAnonymous(info.features);
    final previous = _privateNonAnonymous[bare];
    if (previous != null && previous != encryptable) {
      _clearRoomAffiliations(bare);
    }
    _privateNonAnonymous[bare] = encryptable;
    _nonAnonymous[bare] = isNonAnonymousRoom(info.features);
    if (isUnlistedPrivateGroup(info.features)) {
      _previewRooms.add(bare);
    } else {
      _previewRooms.remove(bare);
    }
    _roomModeration[bare] = info.features.contains(messageModerateXmlns);
    final form = info.roomInfo;
    if (form == null) {
      _participantsCanChangeSubject[bare] = false;
      _allowInvites[bare] = false;
      _allowPmRaw[bare] = null;
      return;
    }
    final subjectField =
        form.getFieldByVar('muc#roomconfig_changesubject') ??
        form.getFieldByVar('muc#roominfo_changesubject');
    _participantsCanChangeSubject[bare] =
        subjectField != null &&
        subjectField.values.isNotEmpty &&
        subjectField.values.first == '1';

    final inviteField =
        form.getFieldByVar('muc#roomconfig_allowinvites') ??
        form.getFieldByVar('muc#roominfo_allowinvites');
    _allowInvites[bare] =
        inviteField != null &&
        inviteField.values.isNotEmpty &&
        const {'1', 'true'}.contains(inviteField.values.first);

    final pmField = form.getFieldByVar('muc#roomconfig_allowpm');
    _allowPmRaw[bare] = (pmField == null || pmField.values.isEmpty)
        ? null
        : pmField.values.first;
  }

  // Owner/admin affiliation is known from self-presence even if disco fails.
  // For other occupants, wait for the room's anonymity policy.
  bool? _showAffiliates(String bare, RoomState state) {
    final policy = _nonAnonymous[bare];
    final visible = canSeeRoomMemberJids(
      nonAnonymous: policy == true,
      selfAffiliation: state.affiliation?.value ?? 'none',
    );
    return visible || policy != null ? visible : null;
  }

  /// Display and persistence use the same snapshot. Encryption always uses
  /// [roomCryptoMembers], which requires a fresh, complete affiliation list.
  ({GroupChat chat, bool persist}) _roomSnapshot(String bare, RoomState state) {
    final offline = _showAffiliates(bare, state);
    final affiliations = _affiliations[bare];
    final live = roomMembersForDisplay(
      includeOfflineAffiliates: offline == true,
      affiliation: affiliations?.members ?? const [],
      online: state.members.values.map(Occupant.from).toList(),
    );
    // Never fall back to a privileged roster after losing access.
    final saved = offline == false && state.joined
        ? const <Occupant>[]
        : savedRoomMembers(bare);
    final supplement =
        offline == true &&
        affiliations != null &&
        !affiliations.complete &&
        saved.isNotEmpty &&
        affiliations.members.isNotEmpty;
    final roster = resolveRoomRoster(
      live: live,
      saved: supplement
          ? mergeRoomMembers(affiliation: affiliations.members, online: saved)
          : saved,
      complete:
          state.joined &&
          (offline == false ||
              (offline == true &&
                  affiliations?.complete == true &&
                  !_affiliationRequests.containsKey(bare))),
    );
    final chat = GroupChat(
      roomJid: bare,
      nick: state.nick ?? '',
      occupants: roster.occupants,
      subject: state.subject,
      joined: state.joined,
      capabilities: _roomCapabilities(bare, state),
      canSeeMemberJids: offline ?? roomRosterHasRealJids(roster.occupants),
    );
    return (chat: chat, persist: roster.persist);
  }

  Future<List<Occupant>> roomDisplayMembers(String roomJid) async =>
      (await roomChatForDisplay(roomJid))?.occupants ?? const [];

  List<Occupant> savedRoomMembers(String roomJid) =>
      List<Occupant>.of(_savedMembers[_roomKey(roomJid)] ?? const []);

  Future<GroupChat?> roomChatForDisplay(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final state = await groupChatState(bare);
    return state == null
        ? localRoomChat(bare, nick: '')
        : _roomSnapshot(bare, state).chat;
  }

  /// Offline snapshot from the persisted roster (paint before join/disco).
  GroupChat? localRoomChat(String roomJid, {required String nick}) {
    final bare = JID.fromString(roomJid).toBare().toString();
    final saved = savedRoomMembers(bare);
    if (saved.isEmpty) return null;
    return GroupChat(
      roomJid: bare,
      nick: nick,
      occupants: saved,
      joined: false,
      canSeeMemberJids: roomRosterHasRealJids(saved),
    );
  }

  /// Loads rosters saved by [onRoomRoster]. Called before connect so a marker
  /// that arrives with the first presence can already map nick → real JID.
  void restoreRoomMembers(Map<String, String> jsonByBareJid) {
    _unsavedRosters.clear();
    _savedMembers
      ..clear()
      ..addAll({
        for (final entry in jsonByBareJid.entries)
          entry.key.trim().toLowerCase(): decodeRoomMembers(entry.value),
      });
  }

  String _roomKey(String roomJid) =>
      JID.fromString(roomJid).toBare().toString().toLowerCase();

  /// Affiliation roster for OMEMO (Conversations `MucOptions.getMembers`).
  ///
  /// The picker can open as soon as disco completes. A send must still wait
  /// for the affiliation list, which includes offline members.
  Future<List<Occupant>> roomCryptoMembers(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final epoch = _connectionEpoch;
    final key = _roomKey(bare);
    final join = _mucJoinsInFlight[key];
    if (join != null && (await join).error != null) return const [];
    final state = await groupChatState(bare);
    if (epoch != _connectionEpoch || state?.joined != true) return const [];
    // A profile refresh may already be learning that the room became public.
    if (_roomInfoRequests.containsKey(key)) {
      await queryRoomInformation(bare);
    }
    if (epoch != _connectionEpoch || _privateNonAnonymous[bare] != true) {
      return const [];
    }
    final cached = _affiliations[bare];
    final affiliation =
        cached?.complete == true && !_affiliationRequests.containsKey(bare)
        ? cached
        : await _fetchRoomAffiliations(bare);
    // A failed or invalidated roster must never shrink a send to online users.
    if (affiliation == null ||
        !affiliation.complete ||
        !identical(_affiliations[bare]?.members, affiliation.members)) {
      return const [];
    }
    final online =
        state?.members.values.map(Occupant.from).toList() ?? const <Occupant>[];
    return mergeRoomMembers(affiliation: affiliation.members, online: online);
  }

  /// After join/disco: fetch affiliations when we can see real JIDs
  /// (non-anonymous, or owner/admin) or when private+non-anonymous (OMEMO).
  Future<void> refreshRoomMembership(
    String roomJid, {
    bool force = true,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final epoch = _connectionEpoch;
    final state = await groupChatState(bare);
    if (epoch != _connectionEpoch || state == null || !state.joined) return;
    final includeOffline = _showAffiliates(bare, state);
    if (includeOffline == false) _clearRoomAffiliations(bare);
    final fetch =
        includeOffline == true &&
        (force || _affiliations[bare]?.complete != true);
    final pending = fetch ? _fetchRoomAffiliations(bare) : null;
    // Publish permissions before the admin IQs finish. All callers share
    // the same request and its single completed roster update.
    _publishSnapshot(bare, state);
    await pending;
  }

  void _clearRoomAffiliations(String bare) {
    _affiliationRequests.remove(bare);
    _affiliations.remove(bare);
  }

  /// The member list, picker and send may all need the same pending roster.
  Future<_AffiliationRoster?> _fetchRoomAffiliations(String bare) =>
      _affiliationRequests.putIfAbsent(bare, () {
        late final Future<_AffiliationRoster?> request;
        request = _queryRoomAffiliations(bare).then((members) async {
          if (!identical(_affiliationRequests[bare], request)) return null;
          _affiliationRequests.remove(bare);
          _affiliations[bare] = members;
          await _emitRoomState(bare);
          return members;
        });
        return request;
      });

  /// `muc#admin` queries for owner/admin/member (Conversations `fetchMembers`).
  Future<_AffiliationRoster> _queryRoomAffiliations(String bare) async {
    final collected = <String, Occupant>{};
    final lists = await Future.wait([
      for (final affiliation in const ['owner', 'admin', 'member'])
        _queryMucAffiliation(bare, affiliation),
    ]);
    // Some servers return members but deny the owner or admin list. Display
    // confirmed results without persisting them or using them for encryption.
    for (final items in lists.nonNulls) {
      for (final o in items) {
        final key = o.realJid ?? 'nick:${o.nick}';
        collected[key] = o;
      }
    }
    return (
      members: collected.values.toList(),
      complete: !lists.contains(null),
    );
  }

  Future<List<Occupant>?> _queryMucAffiliation(
    String roomJid,
    String affiliation,
  ) async {
    try {
      final result = await _roomRequest(
        mucRequest(
          roomJid,
          mucAdminGetAffiliationQuery(affiliation),
          read: true,
        ),
      );
      return parseMucAdminOccupants(result);
    } catch (e) {
      if (affiliation == 'outcast') rethrow;
      _log.info('muc#admin $affiliation for $roomJid failed: $e');
      return null;
    }
  }

  /// Whether [track] can be used for a groupchat — same checks as send,
  /// so the UI can show [askTrackSubstitute] before anything goes out
  /// (aligned with 1:1 [resolveTrack] + capabilities).
  Future<TrackResolution> resolveGroupchatTrack({
    required String roomJid,
    required Track requested,
  }) async {
    if (requested == Track.none) {
      return const TrackResolution(track: Track.none, blocked: null);
    }
    final targets = await _groupCryptoTargets(roomJid);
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
    if (requested == Track.pq) {
      final blocked = await _roomPqBlockReason(targets);
      return TrackResolution(track: Track.pq, blocked: blocked);
    }
    // Standard: member real JIDs are enough to attempt; encrypt failure is
    // reported after send, same as a stale 1:1 bundle.
    return const TrackResolution(track: Track.standard, blocked: null);
  }

  Future<List<String>> _groupCryptoTargets(String roomJid) async {
    final occupants = await roomCryptoMembers(roomJid);
    final targets = mucCryptoTargets(occupants: occupants, ourBareJid: myJid);
    final db = accountDb;
    final trust = fingerprintTrust;
    if (db == null || trust == null) return targets;
    try {
      final rawExcluded = await db.metaValue('keyless_excluded:$roomJid');
      final rawAccepted = await db.metaValue('keyless_accepted:$roomJid');
      final excluded = <String>{
        if (rawExcluded != null && rawExcluded.isNotEmpty)
          ...(jsonDecode(rawExcluded) as List<dynamic>).map(
            (jid) => jid.toString().toLowerCase(),
          ),
      };
      final accepted = <String>{
        if (rawAccepted != null && rawAccepted.isNotEmpty)
          ...(jsonDecode(rawAccepted) as List<dynamic>).map(
            (jid) => jid.toString().toLowerCase(),
          ),
      };
      if (excluded.isEmpty && accepted.isEmpty) return targets;
      final originalExcluded = {...excluded};
      final originalAccepted = {...accepted};
      final out = <String>[];
      for (final jid in targets) {
        final key = jid.toLowerCase();
        if (!excluded.contains(key) && !accepted.contains(key)) {
          out.add(jid);
          continue;
        }
        // Consent to skip a keyless member expires as soon as an active PQ
        // identity appears, even when the new identity still needs review.
        // Remove both records so a later TrustKeys save cannot restore the old
        // exclusion after this member has recovered a key.
        final rows = await trust.identitiesFor(jid, omemo2: true);
        if (rows.any((r) => r.active && r.deviceId != 0)) {
          excluded.remove(key);
          accepted.remove(key);
          out.add(jid);
          continue;
        }
        if (!excluded.contains(key)) out.add(jid);
      }
      if (excluded.length != originalExcluded.length ||
          !excluded.containsAll(originalExcluded) ||
          accepted.length != originalAccepted.length ||
          !accepted.containsAll(originalAccepted)) {
        await db.setMetaValue(
          'keyless_excluded:$roomJid',
          jsonEncode(excluded.toList()..sort()),
        );
        await db.setMetaValue(
          'keyless_accepted:$roomJid',
          jsonEncode(accepted.toList()..sort()),
        );
      }
      return out;
    } catch (_) {
      return targets;
    }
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
    Future<bool> Function()? onTrustRequired,
  }) async {
    final fallback = replyTo == null || quoteBody == null
        ? null
        : buildReplyFallback(quoteBody, body);
    final wireBody = fallback?.wireBody ?? body;
    final actualBody = sticker?.cleartextBody ?? wireBody;
    final stickerNodes =
        sticker?.encryptedPayloadNodes ?? const <StickerStanzaNode>[];

    if (track == Track.none) {
      final stanzaId = await sendUnencryptedMessage(
        roomBare,
        actualBody,
        requestReceipt: false,
        replyTo: replyTo,
        quoteBody: quoteBody,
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

    // Re-read membership after any confirmation dialog. PQ passes the current
    // recipients to its encryptor, which owns device discovery and trust;
    // classic OMEMO still validates the exact recipients here.
    final targets = await _groupCryptoTargets(roomBare.toString());
    final resolution = targets.isEmpty
        ? TrackResolution(track: track, blocked: TrackBlocked.unknownPeers)
        : track == Track.pq
        ? const TrackResolution(track: Track.pq, blocked: null)
        : await _resolveGroupTargets(targets, track);
    if (!resolution.canSend) {
      return SendOutcome(
        stanzaId: null,
        track: track,
        blocked: resolution.blocked,
      );
    }

    if (track == Track.pq) {
      var result = await _sendGroupPqMessage(
        roomBare,
        actualBody,
        recipientJids: targets,
        replyTo: replyTo,
        quoteBody: quoteBody,
        replyFallback: fallback,
        threadId: threadId,
        threadParent: threadParent,
        correctionId: correctionId,
        originId: originId,
        stickerNodes: stickerNodes,
        fileSharingNodes: fileSharingNodes,
      );
      if (result.stanzaId == null &&
          onTrustRequired != null &&
          _pqTrustNeedsReview(result.blocked) &&
          await onTrustRequired()) {
        result = await _sendGroupPqMessage(
          roomBare,
          actualBody,
          recipientJids: targets,
          replyTo: replyTo,
          quoteBody: quoteBody,
          replyFallback: fallback,
          threadId: threadId,
          threadParent: threadParent,
          correctionId: correctionId,
          originId: originId,
          stickerNodes: stickerNodes,
          fileSharingNodes: fileSharingNodes,
        );
      }
      final stanzaId = result.stanzaId;
      if (stanzaId == null) {
        return SendOutcome(
          stanzaId: null,
          track: Track.pq,
          blocked: _trackBlockedForPq(result.blocked),
        );
      }
      return SendOutcome(stanzaId: stanzaId, track: Track.pq);
    }

    // Track.standard — Conversations ENCRYPTION_AXOLOTL for private non-anon.
    final stanzaId = await sendGroupOmemoMessage(
      roomBare,
      actualBody,
      recipientJids: targets,
      replyTo: replyTo,
      quoteBody: quoteBody,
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
        track: Track.standard,
        blocked: TrackBlocked.standardUnavailable,
      );
    }
    return SendOutcome(stanzaId: stanzaId, track: Track.standard);
  }

  /// Group PQ: each member needs a non-empty OMEMO2 device list (B-track
  /// only — not ∩ with classic devices).
  Future<TrackBlocked?> _roomPqBlockReason(List<String> memberJids) async {
    if (!bTrackReady) return TrackBlocked.pqUnavailable;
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
        final result = await resolveDirectTrack(JID.fromString(jid), Track.pq);
        blocked[index] = result.blocked;
        if (!result.canSend) stop = true;
      },
    );
    return blocked.nonNulls.firstOrNull;
  }

  MessageConfirmation? get _confirmation => _connection
      ?.getManagerById<MessageConfirmation>(MessageConfirmation.managerId);

  Future<String> _sendMessage(String id, Future<void> Function() enqueue) {
    final confirmation = _confirmation;
    if (confirmation == null || state != ConnectionStatus.connected) {
      throw StateError('not connected');
    }
    return confirmation.send(id, enqueue);
  }

  /// PQ groupchat to [roomBare], keys for every PQ device of [recipientJids].
  Future<String?> sendGroupPqMessage(
    JID roomBare,
    String body, {
    required List<String> recipientJids,
    String? replyTo,
    String? quoteBody,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
  }) async {
    final result = await _sendGroupPqMessage(
      roomBare,
      body,
      recipientJids: recipientJids,
      replyTo: replyTo,
      quoteBody: quoteBody,
      replyFallback: replyFallback,
      threadId: threadId,
      threadParent: threadParent,
      correctionId: correctionId,
      originId: originId,
      stickerNodes: stickerNodes,
      fileSharingNodes: fileSharingNodes,
    );
    return result.stanzaId;
  }

  Future<_PqMessageOutcome> _sendGroupPqMessage(
    JID roomBare,
    String body, {
    required List<String> recipientJids,
    String? replyTo,
    String? quoteBody,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
  }) async {
    final track = bTrack;
    if (track == null || !track.ready) {
      return const _PqMessageOutcome(blocked: PqBlockReason.notReady);
    }
    if (recipientJids.isEmpty) {
      return const _PqMessageOutcome(blocked: PqBlockReason.invalidTarget);
    }

    // monocles encryptOmemo2 in a MUC: keys for every member's sessions (our
    // own other devices are always added), SCE <to> is the room.
    final room = roomBare.toBare().toString();
    final result = await track.encrypt(
      recipients: recipientJids,
      to: room,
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
    );
    final encrypted = result.message;
    if (encrypted == null) {
      _log.warning(
        'PQ groupchat send to $room blocked: ${result.blockedReason?.name} '
        '${result.blockedJid ?? ''}',
      );
      return _PqMessageOutcome(
        blocked: result.blockedReason ?? PqBlockReason.noTrustedDevice,
      );
    }

    final mm = _connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null) throw StateError('not connected');
    final id = originId ?? allocateStanzaId();
    // monocles generateOmemo2Chat: everything but routing lives inside the
    // SCE envelope. shouldEncrypt:false keeps classic OMEMO from wrapping
    // the fallback body.
    final stanzaId = await _sendMessage(
      id,
      () => mm.sendMessage(
        roomBare,
        TypedMap<StanzaHandlerExtension>.fromList([
          const MessageBodyData(pqo.omemo2FallbackBody),
          MessageIdData(id),
          StableIdData(id, const []),
          const EmeData(Track.pq, name: pqo.omemo2EmeName),
          PqEncryptedData(encrypted),
          if (sendReadReceipts &&
              (_privateNonAnonymous[roomBare.toBare().toString()] ?? false))
            const MarkableData(true),
        ]),
        type: 'groupchat',
        shouldEncrypt: false,
      ),
    );
    return _PqMessageOutcome(stanzaId: stanzaId);
  }

  /// OMEMO groupchat to [roomBare], keys for [recipientJids] (member real JIDs).
  Future<String?> sendGroupOmemoMessage(
    JID roomBare,
    String body, {
    required List<String> recipientJids,
    String? replyTo,
    String? quoteBody,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
  }) async {
    final connection = _connection;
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
          (_privateNonAnonymous[roomBare.toBare().toString()] ?? false))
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

  /// Joins a group chat at `roomJid` as [nick].
  ///
  /// Returns the error rather than throwing, because a room can refuse for a
  /// dozen ordinary reasons — name taken, room full, password required,
  /// banned — and each needs a different sentence in front of the user.
  ///
  /// Concurrent joins for the same bare room share one in-flight future
  /// so we do not send a second join
  /// presence while the first is still completing.
  Future<RoomJoinResult> joinGroupChat(
    String roomJid,
    String nick, {
    Duration timeout = const Duration(seconds: 20),
    bool resume = false,
    bool creating = false,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final key = bare.toLowerCase();
    final inflight = _mucJoinsInFlight[key];
    if (inflight != null) {
      _log.fine('join $bare already in flight; awaiting');
      return inflight;
    }
    // Register before any await so a concurrent open-chat join cannot start
    // a second presence while hub rejoin is still in disco/join.
    late final Future<RoomJoinResult> future;
    bool cancelled() => !identical(_mucJoinsInFlight[key], future);
    future = () async {
      try {
        final already = await groupChatState(bare);
        if (cancelled()) return (error: RoomNotJoinedError(), info: null);
        final joining = already?.joined != true;
        if (joining) {
          final error = await _joinGroupChatBody(
            bare,
            nick,
            timeout: timeout,
            resume: resume,
          );
          if (cancelled()) return (error: RoomNotJoinedError(), info: null);
          if (error != null) return (error: error, info: null);
          _roomInfoRequests.remove(key);
          _nonAnonymous.remove(bare);
          _clearRoomAffiliations(bare);
        }
        // A locked room has no usable policy until the owner submits the form.
        if (creating) return (error: null, info: null);
        // Some rooms disclose their policy only to occupants. Reuse this
        // post-join response for both MAM and encryption eligibility.
        final info = await queryRoomInformation(bare);
        if (cancelled()) return (error: RoomNotJoinedError(), info: null);
        // Login may rejoin without changing the stored nick. No chat or
        // profile needs to be open for membership to become current.
        unawaited(refreshRoomMembership(bare, force: false));
        if (joining && (_roomMam[key] ?? false)) {
          unawaited(_catchUpRoomArchive(bare));
        }
        return (error: null, info: info);
      } finally {
        if (identical(_mucJoinsInFlight[key], future)) {
          _mucJoinsInFlight.remove(key);
        }
      }
    }();
    _mucJoinsInFlight[key] = future;
    return future;
  }

  Future<MUCError?> _joinGroupChatBody(
    String bare,
    String nick, {
    required Duration timeout,
    required bool resume,
  }) async {
    final manager = muc;
    if (manager == null) return RoomNotJoinedError();
    // Always request empty XEP-0045 history
    // (maxstanzas=0): MAM rooms catch up via [_catchUpRoomArchive]; omitting
    // <history/> lets the MUC dump its default discussion history (Gajim
    // always sends maxchars=0 for the same reason).
    // moxxmpp's joinRoom waits on a completer that its presence handler
    // completes. A MUC service that never answers — wrong address, a service
    // that is not a MUC at all, a server that drops the request — leaves that
    // completer open forever, which is a spinner that never stops and a future
    // that never returns. Bounded here rather than in moxxmpp so the reason
    // reaches the user as text.
    final result = await manager
        .joinRoom(
          JID.fromString(bare),
          nick,
          maxHistoryStanzas: 0,
          resume: resume,
        )
        .timeout(
          timeout,
          // The one error type moxxmpp does not have, which is the point: a
          // service that simply did not answer is a different thing from one
          // that refused, and the user needs to be told which happened.
          onTimeout: () => Result<bool, MUCError>(MucServiceUnresponsive(bare)),
        );
    return result.isType<bool>() ? null : result.get<MUCError>();
  }

  /// Leaves a group chat.
  Future<void> leaveGroupChat(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    _dropRoomState(bare);
    final manager = muc;
    if (manager == null) return;
    final result = await manager.leaveRoom(JID.fromString(bare));
    if (!result.isType<bool>()) {
      _log.info('leaving $roomJid failed: ${result.get<MUCError>()}');
    }
  }

  void _dropRoomState(String bare) {
    final key = _roomKey(bare);
    _mucJoinsInFlight.remove(key);
    _roomInfoRequests.remove(key);
    _roomMam.remove(key);
    _roomStableIds.remove(key);
    _clearRoomAffiliations(bare);
    _privateNonAnonymous.remove(bare);
    _nonAnonymous.remove(bare);
    _participantsCanChangeSubject.remove(bare);
    _allowInvites.remove(bare);
    _allowPmRaw.remove(bare);
    _membersOnly.remove(bare);
    _previewRooms.remove(bare);
    _roomModeration.remove(bare);
    _roomOccupants.add(
      localRoomChat(bare, nick: '') ??
          GroupChat(roomJid: bare, nick: '', occupants: const []),
    );
  }

  /// Subscribe before reading so a late initial read cannot replace a newer
  /// roster or permissions update.
  Stream<GroupChat?> roomOccupants(String roomJid) => Stream.multi((out) {
    final bare = JID.fromString(roomJid).toBare().toString();
    var updated = false;
    final sub = _roomOccupants.stream.listen((chat) {
      if (chat != null && chat.roomJid != bare) return;
      updated = true;
      out.add(chat ?? localRoomChat(bare, nick: ''));
    }, onDone: out.close);
    out.onCancel = sub.cancel;
    roomChatForDisplay(bare).then((chat) {
      if (!updated) out.add(chat);
    }, onError: out.addError);
  });

  /// The current state of [roomJid], or null when we are not in it.
  Future<RoomState?> groupChatState(String roomJid) async =>
      await muc?.getRoomState(JID.fromString(roomJid));

  /// Blocks [items] on the server (XEP-0191).
  ///
  /// Returns false when the server refused or does not support it — which is
  /// most servers. The caller keeps the local block either way: a block the
  /// user was told about is worth honouring on this device even if nothing
  /// else learns about it, because the alternative is "blocking did not work".
  Future<bool> blockOnServer(List<String> items) async {
    final manager = _connection?.getManagerById<BlockingManager>(
      blockingManager,
    );
    if (manager == null || items.isEmpty) return false;
    try {
      if (!await manager.isSupported()) return false;
      return await manager.block(items);
    } catch (e) {
      _log.warning('server refused a block for $items: $e');
      return false;
    }
  }

  /// Removes [items] from the server's block list.
  ///
  /// Best-effort and silent on failure: the local removal has already happened
  /// and telling the user "still blocked" because a server was unreachable
  /// would just teach them not to trust the button.
  Future<void> unblockOnServer(List<String> items) async {
    final manager = _connection?.getManagerById<BlockingManager>(
      blockingManager,
    );
    if (manager == null || items.isEmpty) return;
    try {
      if (!await manager.isSupported()) return;
      await manager.unblock(items);
    } catch (e) {
      _log.fine('could not unblock $items on the server: $e');
    }
  }

  /// XEP-0191 get blocklist (Gajim `request_blocking_list`). Null if unsupported.
  Future<List<String>?> fetchServerBlocklist() async {
    final manager = _connection?.getManagerById<BlockingManager>(
      blockingManager,
    );
    if (manager == null) return null;
    try {
      if (!await manager.isSupported()) return null;
      return await manager.getBlocklist();
    } catch (e) {
      _log.fine('could not fetch server blocklist: $e');
      return null;
    }
  }

  /// The blocked bare JIDs, consulted on every inbound message.
  ///
  /// Held on the service rather than read from the database per stanza: this is
  /// on the hot path for every message, and a database read there would be a
  /// query per message for a list that changes a handful of times a week.
  /// The blocked bare JIDs, consulted on every inbound message.
  ///
  /// Held here rather than read from the database per stanza: this is on the
  /// hot path for every message, and the list changes a handful of times a
  /// week. [AppWiring] keeps it in step with the store.
  Set<String> blockedJids = const {};

  /// Server blocklist pushes (XEP-0191), as distinct add / remove / clear-all.
  Stream<BlocklistChange> get blocklistChanges => _blocklistChanges.stream;
  final _blocklistChanges = StreamController<BlocklistChange>.broadcast();

  /// Attaches the capability resolver used by [_shouldEncrypt].
  void attachCapabilities(CapabilityService service) {
    _capabilities = service;
    // The PQ resolver must consume the same cache/refresh path; never let it
    // read the B-track device list directly.
    bTrack?.attachCapabilities(service);
  }

  CapabilityService? _capabilities;

  ConnectionStatus get state => _state;
  Stream<ConnectionStatus> get stateChanges => _stateChanges.stream;
  final _stateChanges = StreamController<ConnectionStatus>.broadcast();

  void _setState(ConnectionStatus next) {
    if (_state == next) return;
    _state = next;
    if (next != ConnectionStatus.connected) {
      _previewRooms.clear();
      typing.clear();
      presence.clear();
      if (!_presenceChanges.isClosed) _presenceChanges.add(null);
    }
    if (!_stateChanges.isClosed) _stateChanges.add(next);
  }

  Stream<InboundMessage> get inbound => _inbound.stream;

  /// Receipts for messages we sent (XEP-0184).
  Stream<DeliveryReceipt> get deliveryReceipts => _deliveryReceipts.stream;

  /// Read markers for messages we sent (XEP-0333 `<displayed/>`).
  Stream<ReadReceipt> get readReceipts => _readReceipts.stream;

  /// Interop diagnostics. Only format metadata when a listener is present.
  final _rawMessages = StreamController<String>.broadcast();
  Stream<String> get rawMessages => _rawMessages.stream;

  /// Messages the server refused, keyed by the stanza id we sent them with.
  ///
  /// A `<message type='error'/>` carrying our own id means the stanza never
  /// left the server. The most common cause in practice is a service policy
  /// that refuses anything outside mutual subscriptions, which is worth
  /// telling the user about rather than showing a bubble that looks sent.
  Stream<DeliveryFailure> get deliveryFailures => _deliveryFailures.stream;
  final _deliveryFailures = StreamController<DeliveryFailure>.broadcast();

  OmemoManager? get moxxOmemo => _moxxOmemo;
  axolotl.AxolotlOmemoManager? get omemo => _omemo;

  /// PubSub/PEP manager; null until connected. The B track publishes and
  /// fetches its device list and bundles through it.
  PubSubManager? get pubsub => _pubsub;

  /// PubSub notifications carrying a payload, including microblogs and
  /// comments. Other managers also receive these through the regular Event
  /// pipeline; this broadcast stream is for the XEP-0277 service.
  Stream<PubSubNotificationEvent> get pubsubNotifications =>
      _pubsubNotifications.stream;
  final _pubsubNotifications =
      StreamController<PubSubNotificationEvent>.broadcast();

  /// Payload-less PubSub announcements (XEP-0472 / Movim feeds): fetch the
  /// announced item id to obtain its entry.
  Stream<PubSubAnnouncementEvent> get pubsubAnnouncements =>
      _pubsubAnnouncements.stream;
  final _pubsubAnnouncements =
      StreamController<PubSubAnnouncementEvent>.broadcast();

  /// PubSub retraction notifications (posts, comments and likes).
  Stream<PubSubRetractEvent> get pubsubRetracts => _pubsubRetracts.stream;
  final _pubsubRetracts = StreamController<PubSubRetractEvent>.broadcast();

  /// The underlying connection, for callers that need a manager this class
  /// does not wrap (roster edits, presence, diagnostics).
  XmppConnection? get connection => _connection;

  /// The XEP-0045 manager, or null before connecting.
  MUCManager? get muc => _connection?.getManagerById<MUCManager>(mucManager);

  DiscoManager? get disco =>
      _connection?.getManagerById<DiscoManager>(discoManager);

  NickManager? get nick =>
      _connection?.getManagerById<NickManager>(nickManager);

  AnnotationsManager? get annotations =>
      _connection?.getManagerById<AnnotationsManager>(annotationsManager);

  VCardManager? get vcard =>
      _connection?.getManagerById<VCardManager>(vcardManager);

  /// The XEP-0084 avatar manager, or null before connecting.
  UserAvatarManager? get avatarManager =>
      _connection?.getManagerById<UserAvatarManager>(userAvatarManager);

  /// Our own bare JID, or null when not connected.
  ///
  /// Taken from the live session rather than stored, so a reconnect to a
  /// different account cannot leave reactions attributed to the previous one.
  String? get myJid => _connection?.connectionSettings.jid.toBare().toString();

  Future<void> sendAvailablePresence() async {
    await _presenceManager()?.sendPresence(
      show: _ownShow,
      status: _ownStatus.isEmpty ? null : _ownStatus,
      clearStatus: _ownStatus.isEmpty,
    );
  }

  /// Sets and (when connected) broadcasts our RFC 6121 availability.
  Future<void> setOwnPresence(PresenceShow show) async {
    _ownShow = show;
    final manager = _presenceManager();
    if (manager == null) return;
    manager.configure(
      show: show,
      status: _ownStatus.isEmpty ? null : _ownStatus,
      clearStatus: _ownStatus.isEmpty,
    );
    if (_shareStatus && _state == ConnectionStatus.connected) {
      await manager.sendPresence(
        show: show,
        status: _ownStatus.isEmpty ? null : _ownStatus,
        clearStatus: _ownStatus.isEmpty,
      );
    }
  }

  /// Sets our presence status message and broadcasts it when connected.
  Future<bool> setOwnStatus(String status) async {
    final clean = sanitizeStatusMessage(status);
    _ownStatus = clean;
    final manager = _presenceManager();
    if (manager == null) return true;
    manager.configure(
      show: _ownShow,
      status: clean.isEmpty ? null : clean,
      clearStatus: clean.isEmpty,
    );
    if (_shareStatus && _state == ConnectionStatus.connected) {
      await manager.sendPresence(
        show: _ownShow,
        status: clean.isEmpty ? null : clean,
        clearStatus: clean.isEmpty,
      );
    }
    return true;
  }

  PresenceManager? _presenceManager() =>
      _connection?.getManagerById<PresenceManager>(presenceManager);

  /// Asks [peer] for a presence subscription.
  /// Asks [peer] to let us see their presence.
  ///
  /// Returns true when the request was actually sent. False means we already
  /// have it, or the server refused — and either way the caller should not add
  /// a pending row, or the user waits forever for an answer that is not coming.
  Future<bool> requestSubscription(JID peer) async {
    final manager = _presenceManager();
    if (manager == null) return false;
    await manager.requestSubscription(peer.toBare());
    _pendingOutgoing.add(peer.toBare().toString());
    if (!_outgoingRequests.isClosed) {
      _outgoingRequests.add(peer.toBare());
    }
    return true;
  }

  /// XEP-0045 `<decline/>` for a mediated invite we are rejecting.
  Future<void> declineRoomInvite({
    required String roomJid,
    String toInviter = '',
  }) async {
    final manager = muc;
    if (manager == null) return;
    final inviter = toInviter.trim();
    try {
      await manager.declineInvitation(
        JID.fromString(roomJid).toBare(),
        inviter: inviter.isEmpty ? null : JID.fromString(inviter).toBare(),
      );
    } catch (e) {
      _log.warning('decline invite to $roomJid failed: $e');
    }
  }

  /// Bare JIDs we have asked to see, awaiting their answer.
  Stream<JID> get outgoingRequests => _outgoingRequests.stream;
  final _outgoingRequests = StreamController<JID>.broadcast();

  /// Our outgoing requests, as of right now.
  Set<String> get pendingOutgoingRequests => Set.unmodifiable(_pendingOutgoing);
  final _pendingOutgoing = <String>{};

  void resolveOutgoingRequest(JID peer) =>
      _pendingOutgoing.remove(peer.toBare().toString());

  /// Grants a subscription [peer] asked for.
  ///
  /// Without this the relationship stays one-sided and most servers refuse
  /// to route messages between non-contacts, which looks exactly like a
  /// delivery bug.
  /// Declines a request.
  ///
  /// The server is told "no", which is the part that matters: a declined
  /// request means the sender is not told they are subscribed, so they cannot
  /// read our presence afterwards.
  Future<void> rejectSubscription(JID peer) async {
    await _presenceManager()?.rejectSubscriptionRequest(peer.toBare());
    resolveIncomingRequest(peer);
  }

  Future<void> acceptSubscription(JID peer) async {
    await _presenceManager()?.acceptSubscriptionRequest(peer.toBare());
  }

  /// Approves every subscription request that arrives, so a peer can add us
  /// without anyone touching the UI. Returns the peers approved.
  Stream<JID> get subscriptionRequests => _subscriptionRequests.stream;
  final _subscriptionRequests = StreamController<JID>.broadcast();

  bool _carbonsEnabled = false;

  /// True when the last successful [connect] resumed SM (Conversations
  /// `processResumed`). The hub restores local room state separately.
  bool get lastStreamResumed => _lastStreamResumed;

  /// Waits until the post-login carbons/MAM/PEP bundle has finished or its
  /// deadline passed. Bootstrap uses this so it sees the MAM availability
  /// probe, but the UI is already online by then.
  Future<bool> waitForStreamReady() async {
    final ready = _streamReady;
    if (ready == null) return true;
    try {
      await ready.future.timeout(connectDiscoTimeout);
      return true;
    } on TimeoutException {
      return false;
    }
  }

  /// Why the last [connect] failed, for the UI to put in its own words.
  ///
  /// An enum rather than a string: moxxmpp's error classes define no
  /// `toString()`, so interpolating one produced `Instance of
  /// 'NoConnectionPossibleError'` on the login screen, and the wording is the
  /// UI's business anyway — it has to be localized, and this layer has no
  /// business holding user-facing text.
  XmppConnectFailure? lastFailure;

  Future<HistorySyncSetting> _loadHistorySync() async {
    try {
      return await loadHistorySyncSetting(appPrefs);
    } catch (_) {
      return HistorySyncSetting.fallback;
    }
  }

  /// Whether the server advertises the MAM archive (XEP-0313). Queried
  /// lazily; cached per connection.
  bool _mamAvailable = false;

  /// Connects, logs in, and attaches roster/MAM-bootstrap managers.
  /// Returns true on successful SASL + resource binding.
  Future<bool> connect({
    required String jid,
    required String password,
    String? host,
    int? port,
    BaseRosterStateManager? rosterState,
    List<ConferenceBookmark> bookmarks = const [],
  }) async {
    await disconnect();
    final connectEpoch = ++_connectionEpoch;
    final ready = Completer<void>();
    _streamReady = ready;
    _streamLossReported = false;
    _carbonsEnabled = false;
    _mamAvailable = false;
    // A previous attempt's classification must not leak into this one.
    lastFailure = null;
    _setState(ConnectionStatus.connecting);
    _rosterState = rosterState;

    _moxxOmemo = _ResonOmemoManager(
      // Lazy: an OMEMO event can arrive before the device is created.
      () => _omemoOrCreate(),
      // Skip IQs to avoid recursive capability queries. Encrypting bodyless
      // notifications creates empty messages in Conversations. PQ messages
      // already carry ciphertext and must keep their fallback body in clear.
      (toJid, stanza) async =>
          stanza.tag == 'message' &&
          stanza.firstTag('body') != null &&
          stanza.firstTag('encrypted', xmlns: pqo.omemo2Xmlns) == null &&
          await _shouldEncrypt(toJid),
    );
    // Held as a local so the manager can read the blocked list through a
    // closure, and so it survives `disconnect()` — a block is a property of the
    // account, not of the session.
    final blockedInbound = BlockedInboundManager(() => blockedJids, (from) {
      final jid = from.toBare().toString();
      _log.info('dropped a message from blocked $jid before opening it');
    });
    // On web, the optional "host" field may be a full wss:// URL (manual
    // override when host-meta is missing). TCP hosts stay unchanged on IO.
    final websocketOverride =
        (host != null && (host.startsWith('wss:') || host.startsWith('ws:')))
        ? host
        : null;
    // Reconnect is owned by AccountConnectionController — never arm moxxmpp's
    // parallel backoff clock (see plan: delete dual timers).
    final db = accountDb;
    final resource = db == null
        ? null
        : _identity.resource(await ClientIdentity.suffix(db));
    final sm = db == null
        ? null
        : DriftStreamManagementManager(db, requestedResource: resource);
    final connection =
        XmppConnection(
            NeverReconnectPolicy(),
            connectivityManager ?? AlwaysConnectedConnectivityManager(),
            ClientToServerNegotiator(),
            // Native: TCP (+ SOCKS5). Web: RFC 7395 WebSocket + XEP-0156.
            createXmppSocket(websocketUrl: websocketOverride),
          )
          ..connectionSettings = ConnectionSettings(
            jid: JID.fromString(jid),
            // When host is a WebSocket URL, do not pass it as a TCP hostname.
            password: password,
            host: websocketOverride != null ? null : host,
            port: websocketOverride != null
                ? null
                : (port ?? (host != null && host.isNotEmpty ? 5222 : null)),
          );

    if (sm != null) {
      await sm.loadState();
    }

    _carbons = CarbonsManager();
    _pubsub = PubSubManager();
    // A resumed stream can deliver a single bookmark change before any fetch.
    _bookmarks = BookmarksManager()..seedCache(bookmarks);
    final messageManager = MessageManager();
    // The B track rides along as a stanza extension, and moxxmpp only knows
    // how to serialise the ones it ships with. Without this callback the PQ
    // ciphertext is silently dropped and the stanza leaves in plaintext with
    // the "encrypted, use another client" body - the worst possible outcome:
    // it looks like it worked.
    messageManager.registerMessageSendingCallback(pqSendingCallback);
    messageManager.registerMessageSendingCallback(threadSendingCallback);
    messageManager.registerMessageSendingCallback(stickerSendingCallback);
    await connection.registerManagers([
      ?sm,
      MessageConfirmation(() => sm?.isStreamManagementEnabled() ?? false),
      PresenceManager(),
      // XEP-0319 idle timestamp on presence (parsed in moxxmpp).
      IdleManager(),
      DelayedDeliveryManager(),
      SoftwareVersionManager(
        enabled: () => _identity.shareApp,
        allowed: canShareAppInfo,
        operatingSystem: () => _identity.os,
        software: () async {
          final version = await installedAppVersion();
          final name = _identity.app;
          return version == null || name == null
              ? null
              : (name: name, version: version);
        },
      ),
      PresencePrivacyManager(
        () => _shareTimeZone,
        () => _shareStatus,
        (bare) async =>
            await knownContact?.call(bare) == true &&
            !blockedJids.contains(bare),
      ),
      // Inbound data clock for Conversations-style lastPacketReceived.
      _InboundPacketClockManager(() => onInboundPacket?.call()),
      RosterManager(
        rosterState ??
            (_rosterState = TestingRosterStateManager(null, const [])),
      ),
      // XEP-0077 after login: change password and unregister the account.
      InBandRegistrationManager(),
      // Conversations DiscoManager identity + Entity Caps on presence
      // (`http://conversations.im` → our node). Managers' getDiscoFeatures
      // (incl. avatar/nick/bookmarks +notify) register into this disco.
      DiscoManager([_discoIdentity]),
      // XEP-0115: injects <c/> on presence; answers disco#info on ver node.
      EntityCapabilitiesManager(_identity.capsNode),
      JingleManager(
        () => callsEnabled?.call() == true,
        (from, node) async =>
            identical(connection, _connection) &&
            (await onJingle?.call(from, node) ?? false),
      ),
      _pubsub!,
      // XEP-0402 PEP Native Bookmarks (+ XEP-0048 PEP-conversion fallback).
      _bookmarks!,
      messageManager,
      MessageDeliveryReceiptManager(),
      ChatStateManager(),
      // XEP-0333 chat markers (Conversations DisplayedManager / markable).
      ChatMarkerManager(),
      // XEP-0334 hints: chat states use no-store; receipts use store
      // (Conversations DeliveryReceiptManager / ChatStateManager).
      MessageProcessingHintManager(),
      MessageArchiveManagementManager(),
      _carbons!,
      _moxxOmemo!,
      // XEP-0363 slot discovery/request (HTTP PUT/GET stays in HttpFileService).
      HttpFileUploadManager(),
      // XEP-0066 OOB URL parse + send callback.
      OOBManager(),
      // XEP-0447 file-sharing metadata. PQ decrypt injects the encrypted SFS
      // element before message extensions run, so this also covers SFS inside
      // an OMEMO2 SCE envelope.
      SFSManager(),
      // XEP-0380. Without it the received message carries no record of which
      // track the sender used, so every encrypted message from another client
      // would be labelled as unencrypted.
      EmeManager(),
      // XEP-0084 avatars. Needs the PubSub manager, which is why it is
      // registered alongside everything else rather than lazily.
      UserAvatarManager(),
      // XEP-0172 User Nickname (Conversations NickManager).
      NickManager(),
      // XEP-0054 vCard-temp (MUC room avatars via PHOTO).
      VCardManager(),
      AnnotationsManager(),
      // XEP-0045 group chats. Mediated invites are consumed here.
      MUCManager(),
      if (accountDb case final db?)
        RoomActivityManager(
          groupChatState,
          db.recordRoomActivity,
          (jid) => blockedJids.contains(jid),
        ),
      // XEP-0249 direct invites. Same consumption as the mediated form:
      // the stanza is the invitation, not a chat message.
      DirectMucInvitationManager(),
      // XEP-0444 reactions, plus the stable-id manager they depend on: a
      // reaction addresses a message by its origin-id.
      StableIdManager(),
      MessageReactionsManager(),
      // XEP-0461 replies: the quoted text travels in the body fallback, the
      // reference in a <reply> element.
      MessageRepliesManager(),
      // XEP-0297 user forwards (plaintext). Carbons/MAM keep using unpack.
      StanzaForwardingManager(),
      // XEP-0171 Direct: read `<x xmlns='urn:xmpp:langtrans'/>` on
      // incoming messages. No IQ discovery / request / response.
      LanguageTranslationManager(),
      // Peer Message Translation (receive-only merge under parent).
      PeerTransManager(),
      // RFC 6121 <thread/> (monocles message threads).
      ThreadManager(),
      // XEP-0191 blocking. Push events matter: another of our devices
      // blocking someone has to take effect here too.
      BlockingManager(),
      // XEP-0424 and XEP-0308. Both address an earlier message by its
      // origin-id, which is why they sit next to the stable-id manager.
      MessageRetractionManager(),
      // XEP-0425: a moderator retracts someone else's group message. The
      // feature is advertised by the room, so this manager does not add it
      // to our own disco.
      MessageModerationManager(),
      LastMessageCorrectionManager(),
      // XEP-0191: refuse a blocked contact's messages before anything opens
      // them. Ahead of the OMEMO handler by priority; registered here because
      // the only way to control that ordering is to be in the same list.
      blockedInbound,
      // B-track inbound. moxxmpp has no handler for the PQ namespace, so
      // without this an incoming PQ message arrives as the literal fallback
      // body with no error: a silent, perfectly plausible-looking delivery.
      PqIncomingManager(_decryptIncomingPq, (failure) {
        _log.warning('inbound PQ message not opened: ${failure.reason}');
      }),
      // XEP-0449 sticker marker + XEP-0447 file-sharing metadata. Registered
      // by us rather than moxxmpp's StickersManager, which assumes every
      // sticker carries a `pack` attribute.
      StickerInboundManager(),
    ]);
    await connection.registerFeatureNegotiators([
      StartTlsNegotiator(),
      // Preferred order: strongest first. moxxmpp picks the first
      // negotiator whose mechanism the server advertises, so servers
      // without SCRAM-SHA-256 (e.g. conversations.im offers PLAIN and
      // SCRAM-SHA-1 only) still authenticate.
      SaslScramNegotiator(30, '', '', ScramHashType.sha256),
      SaslScramNegotiator(20, '', '', ScramHashType.sha512),
      SaslScramNegotiator(10, '', '', ScramHashType.sha1),
      SaslPlainNegotiator(),
      // Roster versioning (RFC 6121). Without this negotiator registered,
      // RosterManager.requestRoster() dereferences a null negotiator and
      // the whole roster fetch dies - which is the first thing the login
      // flow does.
      RosterFeatureNegotiator(),
      ResourceBindingNegotiator(resource: resource),
      if (sm != null)
        StreamManagementNegotiator(), // negotiator has no null form
    ]);

    // RFC 6121: PresenceManager sends initial presence on stream setup.
    // Configure our <show/> before connect so the first broadcast is correct.
    connection
        .getManagerById<PresenceManager>(presenceManager)
        ?.configure(
          show: _ownShow,
          status: _ownStatus.isEmpty ? null : _ownStatus,
          clearStatus: _ownStatus.isEmpty,
        );

    // Conversations advertises OMEMO `…devicelist+notify` as Entity Caps
    // features (DiscoManager.getServiceDescription), never as PubSub nodes.
    connection.getManagerById<DiscoManager>(discoManager)?.addFeatures([
      '$omemoDefactoDevicesNode+notify',
      for (final node in omemoSpecDevicesNodes) '$node+notify',
      '${pqo.omemo2DevicesNode}+notify',
      microblogNode,
      '$microblogNode+notify',
      pubsubSocialFeedNamespace,
      '$pubsubSocialFeedNamespace+notify',
    ]);
    // Include late registrations in the capabilities sent on first presence.
    await _updateIdentity(connection);

    final eventEpoch = _connectionEpoch;
    if (connectEpoch != eventEpoch) {
      await _closeConnection(connection);
      if (identical(_streamReady, ready)) _streamReady = null;
      if (!ready.isCompleted) ready.complete();
      _log.info('connect($jid): superseded during setup');
      return false;
    }
    _streamReadyHandled = false;
    _lastStreamResumed = false;
    final eventSub = connection.asBroadcastStream().listen(
      (event) => _onEvent(event, eventEpoch),
    );
    _eventsSub = eventSub;
    _pendingConnection = connection;
    // shouldReconnect is always false: AccountConnectionController owns retries.
    final result = await connection
        .connect(shouldReconnect: false, waitUntilLogin: true)
        .timeout(
          connectTimeout,
          onTimeout: () {
            _log.warning(
              'connect timed out after ${connectTimeout.inSeconds}s',
            );
            return Result<bool, XmppError>(TimeoutError());
          },
        );

    // A timeout / network-loss teardown / newer connect invalidated this
    // attempt while it was awaiting login. Never let it install a socket.
    if (connectEpoch != _connectionEpoch) {
      if (identical(_pendingConnection, connection)) {
        _pendingConnection = null;
      }
      if (identical(_eventsSub, eventSub)) {
        await _eventsSub?.cancel();
        _eventsSub = null;
      }
      await _closeConnection(connection);
      if (identical(_streamReady, ready)) _streamReady = null;
      if (!ready.isCompleted) ready.complete();
      _log.info('connect($jid): superseded before login completed');
      return false;
    }
    final ok = result.isType<bool>() && result.get<bool>();
    if (!ok) {
      // The raw object goes to the log, where naming the exact class is what a
      // bug report needs; the UI gets the classified reason instead of a Dart
      // type name.
      final error = result.isType<XmppError>() ? result.get<XmppError>() : null;
      lastFailure = error == null
          ? XmppConnectFailure.unknown
          : classifyConnectFailure(error);
      _log.severe('connect failed: $lastFailure ($error)');
      await _eventsSub?.cancel();
      _eventsSub = null;
      await _closeConnection(connection);
    }
    if (identical(_pendingConnection, connection)) _pendingConnection = null;
    _connection = ok ? connection : null;
    _setState(ok ? ConnectionStatus.connected : ConnectionStatus.disconnected);
    if (ok && !_streamReadyHandled) {
      final resumed =
          connection
              .getManagerById<StreamManagementManager>(smManager)
              ?.streamResumed ??
          false;
      _lastStreamResumed = resumed;
      _startAfterStreamReady(resumed: resumed);
    }
    if (!ok) {
      if (identical(_streamReady, ready)) _streamReady = null;
      if (!ready.isCompleted) ready.complete();
    }
    _log.info('connect($jid): $ok');
    return ok;
  }

  /// Starts carbons/MAM/PEP after a fresh bind without putting them on the
  /// login path. Conversations marks the account ONLINE as soon as the session
  /// is bound; these are post-login optimisations and can be slow or hang on a
  /// server that never answers a PEP IQ.
  void _startAfterStreamReady({required bool resumed}) {
    if (_streamReadyHandled) return;
    _streamReadyHandled = true;
    final epoch = _connectionEpoch;
    unawaited(() async {
      try {
        await _afterStreamReady(
          resumed: resumed,
          epoch: epoch,
        ).timeout(connectDiscoTimeout + const Duration(seconds: 5));
      } on TimeoutException {
        _log.warning(
          'stream-ready bundle timed out after '
          '${(connectDiscoTimeout + const Duration(seconds: 5)).inSeconds}s',
        );
      } catch (e, st) {
        _log.warning('stream-ready bundle failed: $e', e, st);
      } finally {
        if (epoch == _connectionEpoch) {
          final ready = _streamReady;
          if (ready != null && !ready.isCompleted) ready.complete();
        }
      }
    }());
  }

  Future<void> _refreshAnnotations() async {
    try {
      await annotations?.fetch();
    } catch (_) {
      // Private storage is optional. Keep the disk copy and retry on demand.
    }
  }

  /// Each connection has fresh local carbons and discovery managers.
  /// Only the existing PEP subscriptions survive a resumed stream unchanged.
  Future<void> _afterStreamReady({
    required bool resumed,
    required int epoch,
  }) async {
    if (epoch != _connectionEpoch) return;
    if (!resumed) unawaited(_refreshAnnotations());
    // Carbons, the MAM disco probe and the own-PEP subscribes do not depend on
    // each other. Start all before awaiting any, and bound each one so a
    // single silent PEP IQ cannot delay the MAM probe's result.
    final results = await Future.wait<Object?>([
      _enableCarbonsSafely().timeout(
        connectDiscoTimeout,
        onTimeout: () {
          _log.warning(
            'carbons enable timed out after ${connectDiscoTimeout.inSeconds}s',
          );
          return false;
        },
      ),
      _isMamAvailable().timeout(
        connectDiscoTimeout,
        onTimeout: () {
          _log.warning(
            'MAM disco timed out after ${connectDiscoTimeout.inSeconds}s',
          );
          return false;
        },
      ),
      if (!resumed)
        _subscribeOwnPep().timeout(
          connectDiscoTimeout,
          onTimeout: () {
            _log.warning(
              'own PEP subscribe timed out after ${connectDiscoTimeout.inSeconds}s',
            );
          },
        ),
    ]);
    if (epoch != _connectionEpoch) return;
    _carbonsEnabled = results[0] as bool;
    _mamAvailable = results[1] as bool;
    _log.info(
      'stream ready (resumed=$resumed) carbons=$_carbonsEnabled '
      'mam=$_mamAvailable',
    );
  }

  /// [CarbonsManager.enableCarbons] with the failure kept inside.
  ///
  /// Carbons are an optimisation: a server that refuses the IQ, or a socket
  /// that dies mid-flight, must not turn an already-authenticated login into a
  /// reported failure — which is what letting the exception escape
  /// [_afterStreamReady] did.
  Future<bool> _enableCarbonsSafely() async {
    final carbons = _carbons;
    if (carbons == null) return false;
    try {
      return await carbons.enableCarbons();
    } catch (e) {
      _log.info('could not enable carbons: $e');
      return false;
    }
  }

  /// Own PEP nodes we explicitly subscribe to after a fresh bind.
  ///
  /// Conversations / Gajim do **not** PubSub-subscribe to `*+notify` — that
  /// string is an Entity Caps disco feature only. Push notifications arrive
  /// because we advertise `…devicelist+notify` on presence `<c/>`. These
  /// bare-node subscribes keep our own list warm; peers are subscribed lazily.
  static const List<String> _subscribedPepNodes = <String>[
    omemoDefactoDevicesNode,
    ...omemoSpecDevicesNodes,
    pqo.omemo2DevicesNode,
    pqo.omemo2BundlesNode,
  ];

  /// Subscribes to our own OMEMO device list so the server pushes device
  /// changes to us (which also keeps our peers' lists fresh when they
  /// republish). Peer nodes are subscribed lazily on first use.
  Future<void> _subscribeOwnPep() async {
    final pm = _pubsub;
    final connection = _connection;
    if (pm == null || connection == null) return;
    final bare = connection.connectionSettings.jid.toBare();
    await Future.wait([
      for (final node in _subscribedPepNodes) _subscribePepNode(pm, bare, node),
    ]);
  }

  /// Subscribes to one PEP node, logging — never propagating — a refusal.
  ///
  /// A subscription that fails is a missing push notification, not a broken
  /// session, and must not abort the other six.
  Future<void> _subscribePepNode(
    PubSubManager pm,
    JID bare,
    String node,
  ) async {
    try {
      final result = await pm.subscribe(bare, node);
      if (!result.isType<bool>() || !result.get<bool>()) {
        _log.fine('could not subscribe to $node: $result');
      }
    } catch (e) {
      _log.fine('could not subscribe to $node: $e');
    }
  }

  /// Subscribes to a peer's OMEMO device list so we learn about new devices
  /// immediately instead of waiting out the capability TTL.
  Future<void> subscribePeerPep(JID peer) async {
    final pm = _pubsub;
    if (pm == null) return;
    final bare = peer.toBare();
    await Future.wait([
      for (final node in _subscribedPepNodes) _subscribePepNode(pm, bare, node),
    ]);
  }

  /// Asks the server whether it keeps a message archive.
  Future<bool> _isMamAvailable() async {
    final dm = _connection?.getManagerById<DiscoManager>(discoManager);
    if (dm == null) return false;
    try {
      return await dm.supportsFeature(
        _connection!.connectionSettings.serverJid,
        mamXmlns,
      );
    } catch (_) {
      return false;
    }
  }

  /// Page size for one MAM query (Conversations `Config.PAGE_SIZE`).
  static const int mamPageSize = 50;

  /// Meta key for the last MAM archive id we have caught up through.
  static const String mamCatchupIdKey = 'mam_catchup_id';

  /// Meta key for the timestamp of the last caught-up archive page.
  static const String mamCatchupTsKey = 'mam_catchup_ts';

  /// Pulls archived messages for one chat (XEP-0313).
  ///
  /// A 1:1 chat queries the account archive with a `with` filter. A room
  /// ([group]) is queried on the room itself, with no `with` field —
  /// Conversations `Query.muc()`. Results are replayed through the normal
  /// inbound pipeline. [beforeId] is an RSM `before` cursor for paging older
  /// history; returns the number of messages the server sent, or null on error.
  Future<int?> fetchHistory(
    JID chatJid, {
    String? beforeId,
    int? pageSize = mamPageSize,
    bool group = false,
  }) async {
    final mm = _connection?.getManagerById<MessageArchiveManagementManager>(
      mamManager,
    );
    final own = _connection?.connectionSettings.jid.toBare();
    if (mm == null || own == null) return null;
    // A room archive is separate from the account archive. Account MAM being
    // off must not block loading a room that advertises MAM itself.
    if (!group && !_mamAvailable) return null;
    final result = await mm.requestMessages(
      group ? chatJid.toBare() : own,
      withJid: group ? null : chatJid.toBare(),
      rsmBefore: beforeId ?? '',
      pageSize: pageSize,
    );
    if (!result.isType<MamQueryResult>()) return null;
    return result.get<MamQueryResult>().count;
  }

  /// One page of messages older than [end] (Conversations `loadMoreMessages`,
  /// [mamPageSize] at a time).
  ///
  /// [beforeId] is the previous page's RSM `<first/>`, used when that page
  /// overlapped messages already on disk. [complete] is the archive's own
  /// flag: true means nothing older matches.
  Future<({int count, bool complete, String? first})?> fetchOlderHistory(
    JID chatJid, {
    required bool group,
    DateTime? end,
    String? beforeId,
  }) async {
    final mm = _connection?.getManagerById<MessageArchiveManagementManager>(
      mamManager,
    );
    final own = _connection?.connectionSettings.jid.toBare();
    if (mm == null || own == null) return null;
    if (!group && !_mamAvailable) return null;
    final cursor = (beforeId != null && beforeId.isNotEmpty) ? beforeId : null;
    final result = await mm.requestMessages(
      group ? chatJid.toBare() : own,
      withJid: group ? null : chatJid.toBare(),
      end: cursor == null
          ? end?.toUtc().subtract(const Duration(milliseconds: 1))
          : null,
      rsmBefore: cursor ?? '',
      pageSize: mamPageSize,
    );
    if (!result.isType<MamQueryResult>()) return null;
    final page = result.get<MamQueryResult>();
    return (count: page.count, complete: page.complete, first: page.first);
  }

  /// Pulls a room archive after join, limited by [HistorySyncSetting].
  ///
  /// Count mode takes the newest N messages. Days mode queries from
  /// now − N days and pages until the archive is done, with no message
  /// ceiling (Gajim). Off does nothing. A private room uses the same
  /// window; there is no unlimited sync.
  Future<void> _catchUpRoomArchive(String roomJid) async {
    final setting = await _loadHistorySync();
    if (setting.mode == HistorySyncMode.off) return;
    final mm = _connection?.getManagerById<MessageArchiveManagementManager>(
      mamManager,
    );
    if (mm == null) return;
    final room = JID.fromString(roomJid).toBare();
    if (setting.mode == HistorySyncMode.days) {
      await _pageMamForward(
        mm: mm,
        archive: room,
        start: DateTime.now().toUtc().subtract(Duration(days: setting.days)),
        mode: HistorySyncMode.days,
      );
      return;
    }
    await _pageMamNewest(mm: mm, archive: room, messageLimit: setting.count);
  }

  /// Catch up the account message archive after login.
  ///
  /// Honours [HistorySyncSetting]: off returns immediately, count stops at
  /// the chosen number, days pages the window until the archive reports
  /// complete. A cursor older than the day window is dropped so a long
  /// absence cannot pull history from before the threshold.
  ///
  /// Receipt requests seen during catch-up are postponed and flushed when the
  /// query finishes (`processPostponed`).
  Future<int?> catchUpHistory({
    String? afterId,
    DateTime? start,
    Future<void> Function(String? archiveId, DateTime? timestamp)? saveCursor,
  }) async {
    final setting = await _loadHistorySync();
    if (setting.mode == HistorySyncMode.off) return 0;

    final mm = _connection?.getManagerById<MessageArchiveManagementManager>(
      mamManager,
    );
    final own = _connection?.connectionSettings.jid.toBare();
    if (mm == null || own == null || !_mamAvailable) return null;

    final now = DateTime.now().toUtc();
    final known = (afterId != null && afterId.isNotEmpty) ? afterId : null;
    _mamCatchingUp = true;
    _pendingReceiptRequests.clear();
    String? lastId = known;
    var total = 0;
    try {
      if (setting.mode == HistorySyncMode.days) {
        final window = Duration(days: setting.days);
        final windowStart = now.subtract(window);
        final raw = start?.toUtc();
        final gapTooWide = raw == null || now.difference(raw) >= window;
        final cursor = (known == null || gapTooWide) ? null : known;
        final pageStart = cursor != null
            ? null
            : (raw != null && !gapTooWide ? raw : windowStart);
        final run = await _pageMamForward(
          mm: mm,
          archive: own,
          start: pageStart,
          afterId: cursor,
          mode: HistorySyncMode.days,
        );
        if (run == null) return null;
        total = run.count;
        lastId = run.lastId ?? lastId;
      } else if (known == null) {
        final run = await _pageMamNewest(
          mm: mm,
          archive: own,
          messageLimit: setting.count,
        );
        if (run == null) return null;
        total = run.count;
        lastId = run.lastId;
      } else {
        final run = await _pageMamForward(
          mm: mm,
          archive: own,
          afterId: known,
          mode: HistorySyncMode.count,
          messageLimit: setting.count,
        );
        if (run == null) return null;
        total = run.count;
        lastId = run.lastId ?? lastId;
      }
    } finally {
      _mamCatchingUp = false;
      await _flushPendingReceipts();
    }

    if (saveCursor != null) {
      await saveCursor(lastId, now);
    }
    return total;
  }

  /// Pages forward (`after`) until [historySyncShouldContinue] says stop.
  ///
  /// The id returned is the newest archive id seen, so the next login can
  /// resume. Days mode passes no [messageLimit].
  Future<({int count, String? lastId})?> _pageMamForward({
    required MessageArchiveManagementManager mm,
    required JID archive,
    required HistorySyncMode mode,
    DateTime? start,
    String? afterId,
    JID? withJid,
    int? messageLimit,
  }) async {
    var cursor = (afterId != null && afterId.isNotEmpty) ? afterId : null;
    var pageStart = cursor == null ? start : null;
    var total = 0;
    String? lastId = cursor;
    var page = 0;
    while (historySyncShouldContinue(
      mode: mode,
      complete: false,
      fetched: total,
      cursorAdvanced: true,
      messageLimit: messageLimit,
    )) {
      final pageSize = messageLimit == null
          ? mamPageSize
          : min(mamPageSize, messageLimit - total);
      final result = await mm.requestMessages(
        archive,
        withJid: withJid,
        start: pageStart,
        rsmAfter: cursor,
        pageSize: pageSize,
      );
      if (!result.isType<MamQueryResult>()) {
        _log.warning('MAM page $page failed for ${archive.toBare()}');
        return total == 0 ? null : (count: total, lastId: lastId);
      }
      final pageResult = result.get<MamQueryResult>();
      total += pageResult.count;
      if (pageResult.last != null && pageResult.last!.isNotEmpty) {
        lastId = pageResult.last;
      }
      pageStart = null;
      final next = pageResult.last;
      final advanced =
          pageResult.count > 0 &&
          next != null &&
          next.isNotEmpty &&
          next != cursor;
      _log.info(
        'MAM ${archive.toBare()} page $page: ${pageResult.count} msg(s), '
        'complete=${pageResult.complete}, last=$next',
      );
      if (!historySyncShouldContinue(
        mode: mode,
        complete: pageResult.complete,
        fetched: total,
        cursorAdvanced: advanced,
        messageLimit: messageLimit,
      )) {
        break;
      }
      cursor = next;
      page++;
    }
    return (count: total, lastId: lastId);
  }

  /// Newest [messageLimit] messages, one [mamPageSize] page at a time.
  ///
  /// The id returned is the newest archive id (the first page's `<last/>`),
  /// not the oldest page walked to.
  Future<({int count, String? lastId})?> _pageMamNewest({
    required MessageArchiveManagementManager mm,
    required JID archive,
    required int messageLimit,
    JID? withJid,
  }) async {
    var before = '';
    var total = 0;
    String? newestId;
    var page = 0;
    while (historySyncShouldContinue(
      mode: HistorySyncMode.count,
      complete: false,
      fetched: total,
      cursorAdvanced: true,
      messageLimit: messageLimit,
    )) {
      final result = await mm.requestMessages(
        archive,
        withJid: withJid,
        rsmBefore: before,
        pageSize: min(mamPageSize, messageLimit - total),
      );
      if (!result.isType<MamQueryResult>()) {
        _log.warning('MAM page $page failed for ${archive.toBare()}');
        return total == 0 ? null : (count: total, lastId: newestId);
      }
      final pageResult = result.get<MamQueryResult>();
      newestId ??= (pageResult.last != null && pageResult.last!.isNotEmpty)
          ? pageResult.last
          : null;
      total += pageResult.count;
      final next = pageResult.first;
      final advanced =
          pageResult.count > 0 &&
          next != null &&
          next.isNotEmpty &&
          next != before;
      _log.info(
        'MAM ${archive.toBare()} newest page $page: ${pageResult.count} '
        'msg(s), complete=${pageResult.complete}',
      );
      if (!historySyncShouldContinue(
        mode: HistorySyncMode.count,
        complete: pageResult.complete,
        fetched: total,
        cursorAdvanced: advanced,
        messageLimit: messageLimit,
      )) {
        break;
      }
      before = next!;
      page++;
    }
    return (count: total, lastId: newestId);
  }

  /// Sends postponed XEP-0184 receipts after MAM catch-up
  /// (Conversations `MessageArchiveManager.processPostponed`).
  Future<void> _flushPendingReceipts() async {
    if (_pendingReceiptRequests.isEmpty) return;
    final pending = List<({JID to, String id})>.of(_pendingReceiptRequests);
    _pendingReceiptRequests.clear();
    _log.info('flushing ${pending.length} deferred delivery receipt(s)');
    for (final rr in pending) {
      await sendDeliveryReceipt(rr.to, rr.id);
    }
  }

  /// Answers a peer's XEP-0184 `<request/>` with `<received id='…'/>`.
  ///
  /// Matches Conversations `DeliveryReceiptManager.received`: same chat type
  /// and a `store` hint so the receipt is archived. Gated by
  /// [sendDeliveryReceipts].
  Future<void> sendDeliveryReceipt(JID to, String id) async {
    if (!sendDeliveryReceipts || blockedJids.contains(to.toBare().toString())) {
      return;
    }
    final mm = _connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null || id.isEmpty) return;
    await mm.sendMessage(
      to,
      TypedMap<StanzaHandlerExtension>.fromList([
        MessageDeliveryReceivedData(id),
        const MessageProcessingHintData([MessageProcessingHint.store]),
      ]),
      type: 'chat',
    );
  }

  /// Returns our omemo_dart manager, creating and restoring the device on
  /// first use.
  ///
  /// This is called from moxxmpp's own event handler, so it *will* run
  /// before the app has finished starting: an OMEMO device-list push or a
  /// bundle fetch can arrive during [connect], long before anything has
  /// called [ensureOmemoDevice]. Dereferencing a not-yet-created manager
  /// there crashed the connection outright, so the device is built lazily
  /// here instead.
  ///
  /// Restoring matters: a fresh device id on every start would keep
  /// appending to our own PEP device list and make peers encrypt to
  /// devices we no longer hold keys for.
  Future<axolotl.AxolotlOmemoManager> _omemoOrCreate({
    int opkAmount = 20,
  }) async {
    final existing = _omemo;
    if (existing != null) return existing;
    // Several events can race here; building twice would orphan the first
    // device's keys, so the in-flight initialisation is shared.
    return _omemoInit ??= _buildOmemo(opkAmount: opkAmount).whenComplete(() {
      _omemoInit = null;
    });
  }

  Future<axolotl.AxolotlOmemoManager> _buildOmemo({
    required int opkAmount,
  }) async {
    final bareJid = _connection!.connectionSettings.jid.toBare().toString();

    axolotl.AxolotlDevice device;
    final restored = await deviceStore?.load();
    if (restored != null && restored.jid == bareJid) {
      device = restored;
      _log.info('restored OMEMO device ${await device.deviceId}');
    } else {
      device = await axolotl.AxolotlDevice.generateNewDevice(
        bareJid,
        preKeyCount: opkAmount,
      );
      // Persist immediately (Conversations stores registration id / identity
      // keys at generation). Waiting for a successful PEP publish would
      // regenerate a new device on every failed announce.
      await deviceStore?.save(device);
      _log.info('generated new OMEMO device ${await device.deviceId}');
    }

    final manager = axolotl.AxolotlOmemoManager(
      device,
      fetchDeviceList: _fetchDeviceListDialectAware,
      fetchBundle: _fetchDeviceBundleDialectAware,
      commitDevice: (d) async {
        await deviceStore?.save(d);
      },
    );
    manager.trackPreKeyIds(device.store.preKeyStore.store.keys);
    _omemo = manager;
    return manager;
  }

  /// Device list for [jid] across both OMEMO wire dialects.
  ///
  /// Skips fingerprints that are untrusted **or** inactive (monocles
  /// `isTrustedAndActive` on send). Unknown fingerprints are remembered and
  /// blindly trusted until the security page says otherwise (BTBV). A reliable
  /// PEP read also updates local active/inactive bookkeeping.
  Future<List<int>?> _fetchDeviceListDialectAware(String jid) async {
    final resolved =
        await tracks?.resolveOmemoDevices(JID.fromString(jid)) ??
        (devices: const <int>{}, listReadable: false);
    if (!resolved.listReadable) return null;
    final bare = JID.fromString(jid).toBare().toString();
    final trust = fingerprintTrust;
    await trust?.syncAnnouncedDevices(
      jid: bare,
      announcedIds: resolved.devices,
      omemo2: false,
    );
    if (trust == null) return resolved.devices.toList();
    final out = <int>[];
    for (final id in resolved.devices) {
      final fp = await _fingerprintFor(bare, id, omemo2: false);
      if (fp == null) continue;
      if (await trust.mayEncryptToActive(bare, fp)) out.add(id);
    }
    return out;
  }

  /// Cache → PEP bundle → remember. [omemo2] only switches A/B fetch+store.
  ///
  /// OMEMO2 goes through the B track, which builds the session from the PEP
  /// bundle (monocles `buildSessionFromPEP`) and records the identity and the
  /// PQ pin itself.
  Future<String?> _fingerprintFor(
    String bare,
    int deviceId, {
    required bool omemo2,
  }) async {
    if (omemo2) {
      final fp = await bTrack?.peerFingerprint(bare, deviceId);
      return fp == null ? null : FingerprintTrustStore.normalize(fp);
    }

    final trust = fingerprintTrust;
    final cached = await trust?.fingerprintOfDevice(
      bare,
      deviceId,
      omemo2: false,
    );

    if (cached != null && cached.isNotEmpty) return cached;

    final bundle = await tracks?.getOmemoBundle(JID.fromString(bare), deviceId);
    if (bundle == null) return null;
    final fp = bundle.fingerprint;

    await trust?.rememberDevice(
      jid: bare,
      deviceId: deviceId,
      fingerprint: fp,
      omemo2: false,
    );
    return FingerprintTrustStore.normalize(fp);
  }

  /// Peer device fingerprints from local [OmemoIdentities] only (no network).
  Future<List<PeerFingerprintRow>> peerFingerprintRowsLocal(
    String bareJid,
  ) async {
    final bare = JID.fromString(bareJid).toBare().toString();
    return _peerFingerprintRowsFromStore(bare);
  }

  /// Peer fingerprints for the security UI: optional PEP refresh, then local.
  ///
  /// Pass [refreshFromNetwork]: false to paint cached rows immediately; the
  /// security page refreshes in the background afterwards.
  Future<List<PeerFingerprintRow>> peerFingerprintRows(
    String bareJid, {
    bool refreshFromNetwork = true,
  }) async {
    final bare = JID.fromString(bareJid).toBare().toString();
    if (refreshFromNetwork) {
      try {
        await _refreshPeerFingerprintsFromNetwork(bare);
      } catch (_) {
        // Offline / timeout — keep whatever is already stored.
      }
    }
    return _peerFingerprintRowsFromStore(bare);
  }

  Future<void> _refreshPeerFingerprintsFromNetwork(String bare) async {
    final trust = fingerprintTrust;
    final caps = await capabilitiesFor(JID.fromString(bare));
    if (caps == null) return;
    if (caps.classicReliable) {
      await trust?.syncAnnouncedDevices(
        jid: bare,
        announcedIds: caps.peerDevices,
        omemo2: false,
      );
      for (final id in caps.peerDevices) {
        await _fingerprintFor(bare, id, omemo2: false);
      }
    }
    if (caps.pqReliable) {
      await trust?.syncAnnouncedDevices(
        jid: bare,
        announcedIds: caps.pqDevices,
        omemo2: true,
      );
      for (final id in caps.pqDevices) {
        await _fingerprintFor(bare, id, omemo2: true);
      }
    }
  }

  Future<List<PeerFingerprintRow>> _peerFingerprintRowsFromStore(
    String bare,
  ) async {
    final trust = fingerprintTrust;
    if (trust == null) return const [];
    final stored = await trust.identitiesFor(bare);
    final track = bTrack;
    final rows = <PeerFingerprintRow>[];
    for (final r in stored) {
      if (r.fingerprint.isEmpty || r.deviceId == 0) continue;
      final display = r.omemo2 && track != null
          ? await track.hybridFingerprintFor(r.bareJid, r.fingerprint)
          : null;
      rows.add(
        PeerFingerprintRow(
          peerJid: r.bareJid,
          deviceId: r.deviceId,
          fingerprint: r.fingerprint,
          omemo2: r.omemo2,
          trust: OmemoTrust.parse(r.trust),
          active: r.active,
          displayFingerprint: display,
        ),
      );
    }
    rows.sort((a, b) {
      final byActive = (b.active ? 1 : 0).compareTo(a.active ? 1 : 0);
      if (byActive != 0) return byActive;
      final byPeer = a.peerJid.compareTo(b.peerJid);
      if (byPeer != 0) return byPeer;
      final byStack = (a.omemo2 ? 1 : 0).compareTo(b.omemo2 ? 1 : 0);
      if (byStack != 0) return byStack;
      return a.deviceId.compareTo(b.deviceId);
    });
    return rows;
  }

  /// Fingerprints for a MUC: each occupant with a real JID (monocles trusts
  /// per member, not the room address). Always skips [excludeBareJid] / our
  /// own account so "their fingerprints" never lists this installation.
  Future<List<PeerFingerprintRow>> groupFingerprintRows(
    Iterable<String> memberBareJids, {
    String? excludeBareJid,
    bool refreshFromNetwork = true,
  }) async {
    final skip = (excludeBareJid ?? myJid)?.toLowerCase();
    final rows = <PeerFingerprintRow>[];
    final seen = <String>{};
    for (final raw in memberBareJids) {
      final bare = JID.fromString(raw).toBare().toString();
      if (skip != null && bare.toLowerCase() == skip) continue;
      if (!seen.add(bare)) continue;
      rows.addAll(
        await peerFingerprintRows(bare, refreshFromNetwork: refreshFromNetwork),
      );
    }
    return rows;
  }

  /// Other devices on *our* bare JID (carbons recipients), excluding this
  /// installation's classic / OMEMO2 ids — monocles EditAccount own-keys list.
  ///
  /// Pass [refreshFromNetwork]: false to read [OmemoIdentities] only (Gajim
  /// `get_fingerprints`); the account profile refreshes in the background.
  Future<List<PeerFingerprintRow>> ownOtherDeviceFingerprintRows({
    bool refreshFromNetwork = true,
  }) async {
    final bare = myJid;
    if (bare == null) return const [];
    final classicId = _omemo == null ? null : await _omemo!.getDeviceId();
    final pqId = bTrack?.deviceId;
    final all = await peerFingerprintRows(
      bare,
      refreshFromNetwork: refreshFromNetwork,
    );
    return [
      for (final r in all)
        if (r.omemo2
            ? (pqId == null || r.deviceId != pqId)
            : (classicId == null || r.deviceId != classicId))
          r,
    ];
  }

  /// Set Gajim-style trust for one peer fingerprint.
  ///
  /// Does not rewrite historical `messages.enc_mode` (Gajim keeps the
  /// snapshot taken at send/receive).
  Future<void> setPeerFingerprintTrust({
    required String bareJid,
    required String fingerprint,
    required FingerprintTrust trust,
  }) async {
    final store = fingerprintTrust;
    if (store == null) return;
    final bare = JID.fromString(bareJid).toBare().toString();
    await store.setTrust(bare, fingerprint, trust);
    // Refresh the classic encrypt target cache with the new trust filter.
    final om = _omemo;
    if (om != null) {
      final filtered =
          await _fetchDeviceListDialectAware(bare) ?? const <int>[];
      await om.onDeviceListUpdate(bare, filtered);
    }
  }

  /// Delete one stored fingerprint, e.g. an inactive own device the user
  /// explicitly removed. Verified devices must be distrusted first in the UI.
  Future<void> removePeerFingerprint({
    required String bareJid,
    required String fingerprint,
  }) async {
    final store = fingerprintTrust;
    if (store == null) return;
    final bare = JID.fromString(bareJid).toBare().toString();
    await store.deleteIdentity(bare, fingerprint);
    final om = _omemo;
    if (om != null) {
      final filtered =
          await _fetchDeviceListDialectAware(bare) ?? const <int>[];
      await om.onDeviceListUpdate(bare, filtered);
    }
  }

  /// Bundle for one device across both OMEMO wire dialects.
  Future<axolotl.AxolotlBundle?> _fetchDeviceBundleDialectAware(
    String jid,
    int deviceId,
  ) async {
    return tracks?.getOmemoBundle(JID.fromString(jid), deviceId);
  }

  /// Creates (or restores) our OMEMO device and publishes its bundle if needed.
  ///
  /// Safe to call before the device exists — see [_omemoOrCreate] for why
  /// the creation cannot assume it is the first caller.
  ///
  /// Conversations `publishBundlesIfNeeded`: top up local OPKs, then reconcile
  /// against PEP and skip the write when the classic bundle is current.
  Future<int> ensureOmemoDevice({int opkAmount = 20}) async {
    final manager = await _omemoOrCreate(opkAmount: opkAmount);
    final id = await manager.getDeviceId();
    final device = await manager.getDevice();
    final bare = JID.fromString(
      _connection!.connectionSettings.jid.toBare().toString(),
    );

    // Local keys must outlive a flaky PEP publish (Conversations keeps the
    // registration id / identity pair in account DB independently of announce).
    await deviceStore?.save(device);

    // Replenish before reconcile so a drained pool forces a republish
    // (Conversations generates the shortfall inside publishBundlesIfNeeded).
    await replenishPrekeys(target: opkAmount);
    final bundle = await manager.getLocalBundle();

    // Classic stack only — never touches OMEMO2 / PQ nodes.
    final published = tracks == null
        ? await _moxxOmemo!
              .publishBundle(bundle)
              .then(
                // moxxmpp's payload bool is
                // `deviceBundlePublish.isType<PubSubError>()` — true means
                // failure.
                (r) => r.isType<bool>() && !r.get<bool>(),
                onError: (_) => false,
              )
        : await tracks!.publishOmemoBundleIfNeeded(
            bare,
            bundle,
            minPreKeys: opkAmount,
          );
    if (!published) {
      _log.warning('OMEMO bundle publish reported failure');
    }
    return id;
  }

  /// Conversations `regenerateKeys` for the **legacy / A-track** stack only.
  ///
  /// When [wipeOther] is true, the classic PEP device list is replaced with
  /// only our new id. OMEMO2 / PQ keys are untouched (use [regenerateOmemo2Keys]).
  Future<int> regenerateOmemoKeys({bool wipeOther = false}) async {
    _omemo = null;
    _omemoInit = null;
    await deviceStore?.clear();
    final id = await ensureOmemoDevice();
    if (wipeOther) {
      await wipeOtherOmemoDevices();
    }
    _capabilities?.invalidateAll();
    return id;
  }

  /// Regenerate the **OMEMO2 / PQ** identity (classical IK + ML-DSA-87).
  Future<bool> regenerateOmemo2Keys({bool wipeOther = false}) async {
    final track = bTrack;
    final bare = _connection?.connectionSettings.jid.toBare().toString();
    if (track == null || bare == null) return false;
    final classicId = omemo == null ? null : await omemo!.getDeviceId();
    final ok = await track.regenerate(
      bareJid: bare,
      classicDeviceId: classicId,
      wipeOther: wipeOther,
    );
    if (ok) _capabilities?.invalidateAll();
    return ok;
  }

  /// Wipe other devices from the **classic OMEMO** PEP announcement only.
  ///
  /// Parallel to [BTrackManager.wipeOtherDevices] on the B stack.
  Future<bool> wipeOtherOmemoDevices() async {
    final manager = await _omemoOrCreate();
    final id = await manager.getDeviceId();
    final bare = JID.fromString(
      _connection!.connectionSettings.jid.toBare().toString(),
    );
    final trackManager = tracks;
    if (trackManager == null) {
      _log.warning('wipeOtherOmemoDevices: dual-track manager not wired');
      return false;
    }
    final ok = await trackManager.publishOmemoDeviceIds(bare, {id});
    if (ok) {
      // Conversations wipeOtherPepDevices leaves only this id on PEP; the
      // local publish history must match or the next merge will treat the
      // wiped ids as still ours and put them back.
      await trackManager.replacePublishedOmemoDevices({id});
      _capabilities?.invalidateAll();
    }
    return ok;
  }

  /// Wipe other devices from the **OMEMO2 / PQ** PEP announcement only
  /// (monocles stack-separate clear).
  Future<bool> wipeOtherOmemo2Devices() async {
    final track = bTrack;
    if (track == null) return false;
    final ok = await track.wipeOtherDevices();
    if (ok) _capabilities?.invalidateAll();
    return ok;
  }

  /// Publishes our standard-OMEMO bundle in both wire dialects.
  ///
  /// The app sets this so [ensureOmemoDevice] does not have to reach back
  /// into the provider graph.
  DualTrackManager? tracks;

  /// Tops the one-time-prekey pool back up to [target] and republishes the
  /// bundle. omemo_dart burns one OPK per new inbound session, so without
  /// this the pool drains and later sessions lose forward secrecy by
  /// falling back to the signed prekey.
  ///
  /// Call after [ensureOmemoDevice]; safe to call repeatedly.
  Future<int> replenishPrekeys({int target = 20}) async {
    final om = _omemo;
    if (om == null) return 0;
    // The manager commits the new pool through commitDevice under its lock.
    return (await om.replenishPreKeys(target)).length;
  }

  /// Creates and publishes our B-track (PQ) device.
  ///
  /// Safe to call when the B track is unavailable; returns false then.
  Future<bool> initialiseBTrack() async {
    final track = bTrack;
    if (track == null) return false;
    final bare = _connection?.connectionSettings.jid.toBare().toString();
    if (bare == null) return false;
    // Same registration id on both stacks (monocles); keys stay separate.
    final classicId = omemo == null ? null : await omemo!.getDeviceId();
    track
      ..sendKeyTransport = _sendPqKeyTransport
      ..trustedOrPreviouslyResponded = _trustedOrPreviouslyResponded;
    return track.initialise(bare, classicDeviceId: classicId);
  }

  /// Whether our PQ bundle is published and ready to use.
  bool get bTrackReady => bTrack?.ready ?? false;

  /// Fetches the roster and returns **every** entry.
  ///
  /// The returned list must come from the local cache, not from the IQ.
  /// With RFC 6121 versioning a server that has nothing to report answers
  /// with an empty `<iq/>`, and moxxmpp faithfully turns that into an empty
  /// item list — so returning it would empty the contact list on every start
  /// after the first. The cache already holds the delta applied, so it is
  /// the authoritative full roster.
  Future<List<XmppRosterItem>> requestRoster() async {
    final rm = _connection?.getManagerById<RosterManager>(rosterManager);
    if (rm == null) return const [];
    await rm.requestRoster();
    final cached = await _rosterState?.loadRosterCache();
    return cached?.roster ?? const [];
  }

  /// The roster store in use, so [requestRoster] can read the full list.
  BaseRosterStateManager? _rosterState;

  /// Opens an inbound B-track message (monocles `parseOmemo2Chat`).
  Future<PqIncomingResult> _decryptIncomingPq(
    Stanza stanza,
    DateTime? stanzaTimestamp,
    bool live,
  ) async {
    final payload = extractPqPayload(stanza);
    if (payload == null) {
      throw StateError('invalid OMEMO2 message');
    }
    // Key transport (no payload): not dispatched for chat messages.
    if (!payload.hasPayload) return const PqIncomingResult.ignore();
    final track = bTrack;
    if (track == null || !track.ready) {
      throw StateError('the post-quantum track is not ready');
    }
    final senderBare = await _pqSenderBareJid(stanza);
    if (senderBare == null) {
      throw StateError('OMEMO2 message in anonymous conference, no origin');
    }
    // XEP-0420 §4.5 expected <to>: the room in a MUC, our bare JID for an
    // incoming 1:1 message, the counterpart for a carbon of our own message.
    final own = myJid?.toLowerCase();
    final String? expectedTo;
    final isGroup = stanza.attributes['type'] == 'groupchat';
    if (isGroup) {
      expectedTo = JID.fromString(stanza.from!).toBare().toString();
    } else if (senderBare.toLowerCase() == own) {
      final to = stanza.to;
      expectedTo = to == null ? own : JID.fromString(to).toBare().toString();
    } else {
      expectedTo = own;
    }
    try {
      final result = await track.decrypt(
        payload,
        from: senderBare,
        expectedTo: expectedTo,
        stanzaTimestamp: stanzaTimestamp,
        live: live,
        privateNonAnonymousRoom:
            isGroup && (_privateNonAnonymous[expectedTo] ?? false),
      );
      final content = result.content;
      if (content == null) return const PqIncomingResult.ignore();
      return PqIncomingResult.content(content);
    } on pqo.Omemo2CryptoException catch (e) {
      // A copy of a message we already opened (MAM + live, carbon + archive):
      // the original is already shown.
      if (e.isDuplicate) return const PqIncomingResult.ignore();
      rethrow;
    }
  }

  /// Sends an OMEMO2 key-transport stanza (monocles
  /// `generateOmemo2KeyTransportMessage`): no body, a store hint and EME.
  Future<void> _sendPqKeyTransport(
    String bareJid,
    pqo.Omemo2EncryptedMessage message,
  ) async {
    final connection = _connection;
    if (connection == null) return;
    await connection.sendStanza(
      StanzaDetails(
        Stanza.message(
          to: bareJid,
          type: 'chat',
          id: allocateStanzaId(),
          children: [
            PqEncryptedData(message).toXml(),
            pqStoreHint(),
            const EmeData(Track.pq, name: pqo.omemo2EmeName).toXML(),
          ],
        ),
        awaitable: false,
      ),
    );
  }

  /// monocles `trustedOrPreviouslyResponded`: a roster contact, ourselves, or
  /// a chat we have sent messages in.
  Future<bool> _trustedOrPreviouslyResponded(String bareJid) async {
    final bare = bareJid.toLowerCase();
    if (bare == myJid?.toLowerCase()) return true;
    final roster = await _rosterState?.loadRosterCache();
    if (roster?.roster.any((i) => i.jid.toLowerCase() == bare) ?? false) {
      return true;
    }
    return await accountDb?.hasSentMessagesTo(bare) ?? false;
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

  /// Bare JID whose PQ bundle binds the inbound session.
  ///
  /// 1:1: stanza `from` bare. Groupchat: occupant's real JID when the room
  /// publishes it (non-anonymous); otherwise null — we cannot open a KEX
  /// without knowing who sent it.
  Future<String?> _pqSenderBareJid(Stanza stanza) async {
    final fromRaw = stanza.from;
    if (fromRaw == null || fromRaw.isEmpty) return null;
    final from = JID.fromString(fromRaw);
    if (stanza.attributes['type'] != 'groupchat') {
      return from.toBare().toString();
    }
    final state = await groupChatState(from.toBare().toString());
    final nick = from.resource;
    if (nick.isEmpty || state == null) return null;
    final member = state.members[nick];
    final real = member?.realJid;
    if (real == null) return null;
    return real.toBare().toString();
  }

  /// Encrypts and sends [body] on the PQ track. Device discovery, session
  /// setup and trust are part of this real send attempt; a failure returns
  /// null to the compatibility wrapper while [sendOnTrack] keeps its reason.
  ///
  /// Keys go only to PQ devices. Non-PQ handsets of the same account simply
  /// do not receive a copy. If the peer has no PQ devices, or encryption
  /// fails for every PQ device, we return null instead of emitting
  /// unreadable ciphertext (invariant 1).
  Future<String?> sendPqMessage(
    JID to,
    String body, {
    bool requestReceipt = true,
    String? replyTo,
    String? quoteBody,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
  }) async {
    final result = await _sendPqMessage(
      to,
      body,
      requestReceipt: requestReceipt,
      replyTo: replyTo,
      quoteBody: quoteBody,
      replyFallback: replyFallback,
      threadId: threadId,
      threadParent: threadParent,
      correctionId: correctionId,
      originId: originId,
      stickerNodes: stickerNodes,
      fileSharingNodes: fileSharingNodes,
    );
    return result.stanzaId;
  }

  Future<_PqMessageOutcome> _sendPqMessage(
    JID to,
    String body, {
    bool requestReceipt = true,
    String? replyTo,
    String? quoteBody,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
    List<StickerStanzaNode> fileSharingNodes = const <StickerStanzaNode>[],
  }) async {
    final track = bTrack;
    if (track == null || !track.ready) {
      return const _PqMessageOutcome(blocked: PqBlockReason.notReady);
    }

    final peer = to.toBare().toString();
    final withSelf = peer.toLowerCase() == myJid?.toLowerCase();
    final result = await track.encrypt(
      recipients: [peer],
      to: peer,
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
        'PQ send to $peer blocked: ${result.blockedReason?.name} '
        '${result.blockedJid ?? ''}',
      );
      return _PqMessageOutcome(
        blocked: result.blockedReason ?? PqBlockReason.noTrustedDevice,
      );
    }

    final mm = _connection?.getManagerById<MessageManager>(messageManager);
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
          if (requestReceipt && sendDeliveryReceipts && !withSelf)
            const MessageDeliveryReceiptData(true),
          // XEP-0333: peers may answer with <displayed/> (Conversations markable).
          if (sendReadReceipts) const MarkableData(true),
          const EmeData(Track.pq, name: pqo.omemo2EmeName),
          PqEncryptedData(encrypted),
        ]),
        type: 'chat',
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
  Future<String?> sendOmemoMessage(
    JID to,
    String body, {
    bool requestReceipt = true,
    String? replyTo,
    String? quoteBody,
    ReplyFallback? replyFallback,
    String? threadId,
    String? threadParent,
    String? correctionId,
    String? originId,
    List<StickerStanzaNode> stickerNodes = const <StickerStanzaNode>[],
  }) async {
    final mm = _connection?.getManagerById<MessageManager>(messageManager);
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
    final connection = _connection;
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
          (!isGroup || (_privateNonAnonymous[to.toBare().toString()] ?? false)))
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

  Future<String?> sendUnencryptedMessage(
    JID to,
    String body, {
    bool requestReceipt = true,
    String? replyTo,
    String? quoteBody,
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
    final connection = _connection;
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
      // XEP-0184 receipts are 1:1. A private non-anonymous room does take
      // XEP-0333 `<markable/>` so members can answer with `<displayed/>`
      // (Conversations `isPrivateAndNonAnonymous`).
      if (requestReceipt && sendDeliveryReceipts && !isGroup)
        MessageDeliveryReceiptData(true).toXML(),
      if (sendReadReceipts &&
          (!isGroup || (_privateNonAnonymous[to.toBare().toString()] ?? false)))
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

  /// Publishes our typing state to [to] (XEP-0085).
  ///
  /// Aligned with Conversations `ChatStateManager`:
  /// - gated by [sendTypingNotifications] (`chat_states` pref)
  /// - only send when the state actually changes
  /// - empty composer → `active` (DEFAULT_CHAT_STATE)
  /// - idle after typing → `paused`
  /// - `no-store` hint so the notification is not archived
  Future<void> sendChatState(JID to, TypingState state) async {
    if (!sendTypingNotifications ||
        _state != ConnectionStatus.connected ||
        blockedJids.contains(to.toBare().toString())) {
      return;
    }
    final mm = _connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null) return;
    final xmppState = switch (state) {
      TypingState.composing => ChatState.composing,
      TypingState.paused => ChatState.paused,
      // Conversations Config.DEFAULT_CHAT_STATE = Active.
      TypingState.inactive => ChatState.active,
    };
    await mm.sendMessage(
      to,
      TypedMap<StanzaHandlerExtension>.fromList([
        xmppState,
        const MessageProcessingHintData([MessageProcessingHint.noStore]),
      ]),
      type: 'chat',
    );
  }

  /// Sends XEP-0333 `<displayed id='…'/>` for a message we have read.
  ///
  /// Conversations `DisplayedManager.displayed` — gated by [sendReadReceipts].
  /// A room marker is `type='groupchat'` and [messageId] is the room's
  /// stanza-id, not the sender's origin-id.
  Future<void> sendDisplayedMarker(
    JID to,
    String messageId, {
    bool groupchat = false,
  }) async {
    if (!sendReadReceipts || blockedJids.contains(to.toBare().toString())) {
      return;
    }
    final mm = _connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null || messageId.isEmpty) return;
    await mm.sendMessage(
      to,
      TypedMap<StanzaHandlerExtension>.fromList([
        ChatMarkerData(ChatMarker.displayed, messageId),
        const MessageProcessingHintData([MessageProcessingHint.store]),
      ]),
      type: groupchat ? 'groupchat' : 'chat',
    );
  }

  /// Optional [ThreadData] for MessageManager extension maps.
  ThreadData? _threadExt(String? threadId, String? threadParent) {
    final id = threadId?.trim() ?? '';
    if (id.isEmpty) return null;
    return ThreadData(id: id, parent: threadParent?.trim() ?? '');
  }

  /// XEP-0199 ping for [AccountConnectionController]. Returns true if any
  /// reply (including IQ error) arrived within [pingTimeout].
  Future<bool> sendLivenessPing() async {
    final connection = _connection;
    if (connection == null || _livenessProbeRunning) return false;
    if (_state != ConnectionStatus.connected) return false;
    _livenessProbeRunning = true;
    try {
      final reply = await connection
          .sendStanza(
            pingRequest(connection.connectionSettings.serverJid.toString()),
          )
          .timeout(pingTimeout);
      return reply != null;
    } catch (e) {
      _log.warning('liveness ping failed: $e');
      return false;
    } finally {
      _livenessProbeRunning = false;
    }
  }

  Future<void> disconnect() async {
    _confirmation?.interrupt();
    _streamReadyHandled = false;
    // Invalidate in-flight post-login work before tearing down the managers it
    // reads.
    _connectionEpoch++;
    _affiliationRequests.clear();
    _affiliations.clear();
    _nonAnonymous.clear();
    _privateNonAnonymous.clear();
    _participantsCanChangeSubject.clear();
    _allowInvites.clear();
    _allowPmRaw.clear();
    _membersOnly.clear();
    _previewRooms.clear();
    _roomModeration.clear();
    _roomMam.clear();
    _roomStableIds.clear();
    _roomOccupants.add(null);
    _roomInfoRequests.clear();
    _mucJoinsInFlight.clear();
    final ready = _streamReady;
    _streamReady = null;
    if (ready != null && !ready.isCompleted) ready.complete();
    await _eventsSub?.cancel();
    _eventsSub = null;
    final live = _connection;
    _connection = null;
    final pending = _pendingConnection;
    _pendingConnection = null;
    final closes = <Future<void>>[
      if (live != null) _closeConnection(live),
      if (pending != null && !identical(pending, live))
        _closeConnection(pending),
    ];
    if (closes.isNotEmpty) await Future.wait(closes);
    _setState(ConnectionStatus.disconnected);
  }

  Future<void> _closeConnection(XmppConnection connection) async {
    try {
      await connection.disconnect().timeout(_socketCloseTimeout);
    } on TimeoutException {
      _log.warning(
        'socket close timed out after ${_socketCloseTimeout.inSeconds}s',
      );
    } catch (e, st) {
      _log.warning('socket close failed (already gone): $e', e, st);
    }
  }

  /// Republishes a room's state after any presence event for it.
  ///
  /// Re-read from the manager rather than patched from the event, because the
  /// events arrive in an order the server chooses and a patch applied in the
  /// wrong order leaves the member list permanently wrong with nothing to
  /// correct it.
  final _roomOccupants = StreamController<GroupChat?>.broadcast();

  /// Affiliation stubs from `muc#admin` (owner/admin/member), keyed by bare room.
  final _affiliations = <String, _AffiliationRoster>{};
  final _affiliationRequests = <String, Future<_AffiliationRoster?>>{};
  final _roomInfoRequests = <String, Future<RoomInformation?>>{};

  /// Last non-empty display roster per lowercased bare room JID.
  final _savedMembers = <String, List<Occupant>>{};
  final _unsavedRosters = <String>{};

  /// Writes that roster. Set by the account hub; the connection has no database.
  Future<void> Function(GroupChat room)? onRoomRoster;

  /// Whether [roomJid] is Conversations `isPrivateAndNonAnonymous`.
  final _privateNonAnonymous = <String, bool>{};

  /// Disco `muc_nonanonymous`.
  final _nonAnonymous = <String, bool>{};

  /// Conversations `participantsCanChangeSubject` from disco roominfo/config.
  final _participantsCanChangeSubject = <String, bool>{};

  /// Conversations `allowInvites` / `membersOnly` / raw allowpm from disco.
  final _allowInvites = <String, bool>{};
  final _membersOnly = <String, bool>{};
  final _previewRooms = <String>{};
  bool allowsRoomPreviews(String roomJid) => _previewRooms.contains(roomJid);
  final _allowPmRaw = <String, String?>{};

  /// Room disco advertises XEP-0425 (`urn:xmpp:message-moderate:1`).
  final _roomModeration = <String, bool>{};

  /// Room disco advertises MAM (`urn:xmpp:mam:2`). Keyed by lowercased bare JID.
  final _roomMam = <String, bool>{};

  /// In-flight [joinGroupChat] by lowercased bare room JID (dedupe hub vs UI).
  final _mucJoinsInFlight = <String, Future<RoomJoinResult>>{};

  /// Room disco advertises XEP-0359 (`urn:xmpp:sid:0`). Same key as [_roomMam].
  final _roomStableIds = <String, bool>{};

  Future<void> _publishRoomState(XmppEvent event) async {
    final roomJid = switch (event) {
      MemberJoinedEvent e => e.roomJid,
      MemberChangedEvent e => e.roomJid,
      MemberLeftEvent e => e.roomJid,
      MemberChangedNickEvent e => e.roomJid,
      OwnDataChangedEvent e => e.roomJid,
      RoomSubjectChangedEvent e => e.roomJid,
      _ => null,
    };
    if (roomJid == null) return;
    final bare = roomJid.toBare().toString();
    if (event is OwnDataChangedEvent) {
      return refreshRoomMembership(bare, force: false);
    }
    await _emitRoomState(bare);
  }

  Future<void> _emitRoomState(String bare) async {
    final epoch = _connectionEpoch;
    final state = await groupChatState(bare);
    if (state == null || epoch != _connectionEpoch || _roomOccupants.isClosed) {
      return;
    }
    _publishSnapshot(bare, state);
  }

  void _publishSnapshot(String bare, RoomState state) {
    final (:chat, :persist) = _roomSnapshot(bare, state);
    _roomOccupants.add(chat);
    if (!persist) return;
    final key = _roomKey(bare);
    if (!_unsavedRosters.remove(key) &&
        const ListEquality<Occupant>().equals(
          _savedMembers[key],
          chat.occupants,
        )) {
      return;
    }
    _savedMembers[key] = chat.occupants;
    unawaited(_saveRoster(key, chat));
  }

  Future<void> _saveRoster(String key, GroupChat chat) async {
    try {
      await onRoomRoster?.call(chat);
    } catch (error, stack) {
      // Keep the current roster usable and retry on the next complete snapshot.
      if (identical(_savedMembers[key], chat.occupants)) {
        _unsavedRosters.add(key);
      }
      _log.warning('Cannot save room members', error, stack);
    }
  }

  /// Disco `muc_membersonly` for [roomJid]. False until that disco result lands.
  bool isMembersOnly(String roomJid) {
    final bare = JID.fromString(roomJid).toBare().toString();
    return _membersOnly[bare] ?? false;
  }

  void _reportStreamLoss(int epoch) {
    if (epoch != _connectionEpoch || _streamLossReported) return;
    if (_state == ConnectionStatus.connected) return;
    _streamLossReported = true;
    // Null means an ordinary socket drop / TLS read failure: Conversations
    // maps that to OFFLINE and reconnects immediately. A classified
    // non-recoverable stream error keeps its backoff state.
    onStreamLost?.call(lastFailure);
  }

  void _onEvent(XmppEvent event, int epoch) {
    // An event queued by the previous socket must be inert after a reconnect.
    if (epoch != _connectionEpoch) return;
    if (event is ConnectionStateChangedEvent) {
      // moxxmpp's ConnectionStatus is shadowed by ours; use .name.
      final wasConnected = _state == ConnectionStatus.connected;
      final next = switch (event.state.name) {
        'connected' => ConnectionStatus.connected,
        'connecting' => ConnectionStatus.connecting,
        _ => ConnectionStatus.disconnected,
      };
      _setState(next);
      // After login, a drop must reach AccountConnectionController — moxxmpp
      // no longer auto-reconnects (NeverReconnectPolicy). Defer one turn so a
      // NonRecoverableErrorEvent that follows the state change can supply the
      // classification first.
      if (wasConnected && next == ConnectionStatus.disconnected) {
        // A zero timer (not a microtask) lets the NonRecoverableErrorEvent
        // that follows the state change arrive first with its classification.
        Timer.run(() => _reportStreamLoss(epoch));
      }
      return;
    }
    if (event is StreamNegotiationsDoneEvent) {
      if (_connection != null && !_streamReadyHandled) {
        _lastStreamResumed = event.resumed;
        _startAfterStreamReady(resumed: event.resumed);
      }
      return;
    }
    if (event is NonRecoverableErrorEvent) {
      lastFailure = classifyConnectFailure(event.error);
      // The state event may have arrived just before this one. Report now with
      // the classified reason for a session that had already finished login.
      if (_streamReadyHandled &&
          !_streamLossReported &&
          _state != ConnectionStatus.connected) {
        _reportStreamLoss(_connectionEpoch);
      }
      return;
    }
    if (event is StanzaSendingCancelledEvent) {
      // A pre-send handler or the transport rejected the message. The
      // unawaited message sender needs this event to update delivery state.
      final stanza = event.data.stanza;
      final id = stanza.id;
      final to = stanza.to;
      if (stanza.tag == 'message' &&
          id != null &&
          id.isNotEmpty &&
          to != null) {
        if (!_deliveryFailures.isClosed) {
          _deliveryFailures.add(
            DeliveryFailure(
              stanzaId: id,
              from: JID.fromString(to),
              reason: describeSendingCancellation(event.data.cancelReason),
            ),
          );
        }
      }
      return;
    }
    if (event is MessageEvent) {
      if (_rawMessages.hasListener) {
        _rawMessages.add(
          'from=${event.from} id=${event.id} type=${event.type} encrypted=${event.encrypted} '
          'error=${event.error} decryptionError=${event.encryptionError}',
        );
      }
      final error = event.encryptionError;
      // Our own message coming back as an error: it was refused, not
      // delivered. Report it so the UI can correct the stored row instead of
      // leaving a bubble that looks sent.
      final stanzaError = event.error;
      if (stanzaError != null) {
        // A bounce is never inbound content: the server echoes the stanza we
        // sent and stamps the peer as `from`. Chat states, receipts and
        // markers come back the same way, so processing one as an incoming
        // message makes our own `composing` look like the peer typing.
        if (event.id != null &&
            event.id!.isNotEmpty &&
            carriesMessageContent(event)) {
          if (!_deliveryFailures.isClosed) {
            _deliveryFailures.add(
              DeliveryFailure(
                stanzaId: event.id!,
                from: event.from,
                reason: describeStanzaError(stanzaError),
              ),
            );
          }
        }
        return;
      }
      // A carbon is our own message from another resource: it must not be
      // stored as an inbound bubble.
      final isCarbon = event.get<CarbonsData>()?.isCarbon ?? false;
      // An undecryptable carbon is not a lost message. It is one of our own
      // outgoing messages mirrored to this resource, encrypted for the
      // *peer's* devices — we were never a recipient, so nobody lost
      // anything. Showing "Unable to decrypt" for it invents a problem.
      if (isCarbon && error != null) {
        _log.fine(
          'dropping undecryptable carbon from ${event.from}: '
          'we were not a recipient of our own message',
        );
        return;
      }
      final mam = event.get<MAMData>();
      final chatState = event.get<ChatState>();
      if (chatState != null &&
          !isCarbon &&
          mam == null &&
          event.get<DelayedMessage>() == null) {
        // Conversations ChatStateManager.process: update UI on change.
        // A body message often carries `active` too — that clears the
        // "is typing" indicator rather than being ignored.
        final typingState = switch (chatState) {
          ChatState.composing => TypingState.composing,
          ChatState.paused => TypingState.paused,
          _ => TypingState.inactive,
        };
        final bare = event.from.toBare().toString().toLowerCase();
        if (!blockedJids.contains(bare)) typing.apply(bare, typingState);
      }

      final inbound = inboundFromMessageEvent(
        event,
        roomStableIds: _roomStableIds,
      );
      if (inbound == null) return;

      // XEP-0184: answer `<request/>` like Conversations DeliveryReceiptManager.
      // Live → send immediately; catch-up → postpone until processPostponed.
      final receiptRequested =
          event.get<MessageDeliveryReceiptData>()?.receiptRequested ?? false;
      if (sendDeliveryReceipts &&
          receiptRequested &&
          event.id != null &&
          event.id!.isNotEmpty &&
          !isCarbon &&
          inbound.peerTrans == null) {
        if (mam != null || _mamCatchingUp) {
          _pendingReceiptRequests.add((to: event.from, id: event.id!));
        } else {
          unawaited(sendDeliveryReceipt(event.from, event.id!));
        }
      }

      _inbound.add(inbound);
    } else if (event is ChatMarkerEvent) {
      // XEP-0333: <received/> is delivery; <displayed/> is read
      // (Conversations DisplayedManager / delivery path).
      if (event.type == ChatMarker.displayed) {
        if (!_readReceipts.isClosed) {
          _readReceipts.add(ReadReceipt(from: event.from, stanzaId: event.id));
        }
      } else if (event.type == ChatMarker.received) {
        if (!_deliveryReceipts.isClosed) {
          _deliveryReceipts.add(
            DeliveryReceipt(from: event.from, stanzaId: event.id),
          );
        }
      }
    } else if (event is DeliveryReceiptReceivedEvent) {
      _deliveryReceipts.add(
        DeliveryReceipt(from: event.from, stanzaId: event.id),
      );
    } else if (event is MucRoomLeftEvent) {
      _dropRoomState(event.roomJid.toBare().toString());
    } else if (event is MucAffiliationsChangedEvent) {
      final bare = event.roomJid.toBare().toString();
      _clearRoomAffiliations(bare);
      unawaited(refreshRoomMembership(bare));
    } else if (event is RoomSubjectChangedEvent ||
        event is MemberJoinedEvent ||
        event is MemberChangedEvent ||
        event is MemberLeftEvent ||
        event is MemberChangedNickEvent ||
        event is OwnDataChangedEvent) {
      unawaited(_publishRoomState(event));
    } else if (event is MucInvitationReceivedEvent) {
      if (!_roomInvites.isClosed) _roomInvites.add(event.invitation);
    } else if (event is VCardAvatarUpdatedEvent) {
      if (event.jid.resource.isEmpty) _cards.invalidate(event.jid.toString());
      // Bare-JID hashes are the contact's own XEP-0153 advertisement. Those
      // faces are loaded with XEP-0084. Only `room/nick` needs a refetch,
      // and only when the hash actually changed (the manager drops repeats).
      if (event.jid.resource.isNotEmpty && !_vcardAvatarUpdates.isClosed) {
        _vcardAvatarUpdates.add(event.jid.toString());
      }
    } else if (event is BlocklistBlockPushEvent) {
      // Another of our devices blocked these. As authoritative as tapping the
      // button here, which is the whole reason this is a server-side list.
      if (!_blocklistChanges.isClosed) {
        _blocklistChanges.add(BlocklistBlocked(event.items.toSet()));
      }
    } else if (event is BlocklistUnblockPushEvent) {
      if (!_blocklistChanges.isClosed) {
        _blocklistChanges.add(BlocklistUnblocked(event.items.toSet()));
      }
    } else if (event is BlocklistUnblockAllPushEvent) {
      if (!_blocklistChanges.isClosed) {
        _blocklistChanges.add(const BlocklistCleared());
      }
    } else if (event is AnnotationsUpdatedEvent) {
      unawaited(accountDb?.cacheContactNotes(event.notes));
    } else if (event is BookmarksUpdatedEvent) {
      if (!_bookmarksChanges.isClosed) _bookmarksChanges.add(null);
    } else if (event is PubSubNotificationEvent) {
      _onPepNotification(event);
      if (!_pubsubNotifications.isClosed) _pubsubNotifications.add(event);
    } else if (event is PubSubAnnouncementEvent) {
      if (!_pubsubAnnouncements.isClosed) _pubsubAnnouncements.add(event);
    } else if (event is PubSubRetractEvent) {
      if (!_pubsubRetracts.isClosed) _pubsubRetracts.add(event);
    } else if (event is PresenceReceivedEvent) {
      // MUC occupant presence is consumed by MUCManager (higher priority).
      // What reaches here is roster / 1:1 availability (RFC 6121 §4).
      final bare = event.data.from.toBare().toString().toLowerCase();
      if (blockedJids.contains(bare)) return;
      presence.apply(
        event.data,
        idleSince: event.data.available ? event.get<IdleData>()?.since : null,
      );
      if (!event.data.available && presence.of(bare) == null) {
        typing.apply(bare, TypingState.inactive);
      }
      if (!_presenceChanges.isClosed) _presenceChanges.add(null);
    } else if (event is SubscriptionRequestReceivedEvent) {
      // Recorded, not approved. Auto-approving means anyone can subscribe and
      // start messaging you with no say in it, which is the whole reason a
      // subscription request exists. Approving is a decision the user makes in
      // the request list.
      //
      // Held as state, not just published as an event: a broadcast stream
      // delivers to whoever is listening *at the time*, so a request that
      // arrives before the UI is listening — a slow start, a widget rebuild, a
      // test that subscribes after asking — would be lost permanently. For
      // something the user is meant to decide on, losing it is not acceptable,
      // and "we told nobody" is indistinguishable from "it never happened".
      final bare = JID.fromString('${event.from}').toBare().toString();
      // Blocked contacts: never surface a request (Gajim-style deny).
      if (blockedJids.contains(bare)) {
        unawaited(rejectSubscription(JID.fromString(bare)));
        _log.info('auto-rejected subscription from blocked $bare');
        return;
      }
      _pendingIncoming.add(bare);
      if (!_incomingRequests.isClosed) {
        _incomingRequests.add(JID.fromString(bare));
      }
      _log.info('subscription request from ${event.from}');
    }
  }

  /// Bare JIDs that have asked to see our presence, awaiting a decision.
  Stream<JID> get incomingRequests => _incomingRequests.stream;
  final _incomingRequests = StreamController<JID>.broadcast();

  /// The requests awaiting a decision, as of right now.
  ///
  /// Current state rather than a stream of arrivals, so a caller that starts
  /// listening late still sees what it missed.
  Set<String> get pendingIncomingRequests => Set.unmodifiable(_pendingIncoming);
  final _pendingIncoming = <String>{};

  /// Forgets [peer]'s request locally, after it has been answered.
  void resolveIncomingRequest(JID peer) =>
      _pendingIncoming.remove(peer.toBare().toString());

  /// A peer added or removed a device, or republished a bundle. Their PQ
  /// capability may have flipped, so the cached answer must go.
  void _onPepNotification(PubSubNotificationEvent event) {
    final node = event.item.node;
    if (!_subscribedPepNodes.contains(node)) {
      return;
    }
    final owner = JID.fromString(event.from).toBare();
    _log.info('PEP change on $node by $owner; dropping cached capabilities');
    _capabilities?.invalidate(owner);
    final track = bTrack;
    track?.invalidatePeer(owner);
    if (track != null && node == pqo.omemo2DevicesNode) {
      final payload = event.item.payload;
      final ids = pqo.omemo2DeviceListFromXml(
        payload.tag == 'devices' && payload.xmlns == pqo.omemo2Xmlns
            ? XmlDocument.parse(payload.toXml()).rootElement
            : null,
      );
      unawaited(
        track.registerDevices(owner.toString(), ids).catchError((Object e) {
          _log.warning('could not apply OMEMO2 device list of $owner: $e');
        }),
      );
    }
    if (!_capabilityChanges.isClosed) _capabilityChanges.add(owner);
  }
}

/// Updates [XmppService.onInboundPacket] on every chunk of socket data.
class _InboundPacketClockManager extends XmppManagerBase {
  _InboundPacketClockManager(this._onPacket)
    : super('org.resonchat.inbound_packet_clock');

  final void Function() _onPacket;

  @override
  String get name => 'InboundPacketClockManager';

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<void> onData() async => _onPacket();
}

/// Renders a stanza error as something worth showing a user.
///
/// The server's own wording is kept verbatim: "Access denied by service
/// policy" and "service-unavailable" call for completely different
/// responses, and paraphrasing them into one generic string would hide that.
String describeStanzaError(StanzaError error) {
  if (error is GenericStanzaError) {
    final text = error.text.isEmpty ? '' : ': ${error.text}';
    return '${error.type}/${error.condition}$text';
  }
  return error.toString();
}

/// Whether a bounced stanza was a message the user actually sent.
///
/// A server echoes the refused stanza verbatim and adds `<error/>`. Chat
/// states, receipts and markers therefore come back looking like ordinary
/// inbound traffic; only a body (or an encrypted payload) marks the stanza as
/// a message whose delivery the user cares about.
bool carriesMessageContent(MessageEvent event) =>
    event.encrypted ||
    event.encryptionError != null ||
    (event.get<MessageBodyData>()?.body ?? '').isNotEmpty;

/// Renders why a pre-send handler cancelled a stanza.
///
/// The interesting case is OMEMO giving up because no recipient device had
/// usable key material — that is not a transport failure and must not be
/// retried as one, but the user still needs to know the message did not go.
String describeSendingCancellation(Object? reason) {
  if (reason is OmemoNotSupportedForContactException) {
    return 'cancel/omemo: this contact has no usable encryption device';
  }
  if (reason is OmemoError) {
    return 'cancel/omemo: the message could not be encrypted';
  }
  return 'cancel: sending was cancelled before the stanza left the client';
}
