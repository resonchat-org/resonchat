// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Account connection lifecycle, manager registration and event dispatch.

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart' as pqo;
import 'package:uuid/uuid.dart';

import 'package:resonchat/account/client_identity.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/domain/profile/status_message.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/local_cache.dart';
import 'package:resonchat/persistence/account/xmpp/trust_store.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/platform/app_version.dart';
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';
import 'package:resonchat/protocols/xmpp/chat/message_archive.dart';
import 'package:resonchat/protocols/xmpp/chat/peertrans_manager.dart';
import 'package:resonchat/protocols/xmpp/connection/connect_failure.dart';
import 'package:resonchat/protocols/xmpp/connection/mam_discovery.dart';
import 'package:resonchat/protocols/xmpp/connection/message_confirmation.dart';
import 'package:resonchat/protocols/xmpp/connection/receipts.dart';
import 'package:resonchat/protocols/xmpp/connection/reconnect_backoff.dart';
import 'package:resonchat/protocols/xmpp/connection/reconnect_policy.dart';
import 'package:resonchat/protocols/xmpp/connection/socket/xmpp_socket.dart';
import 'package:resonchat/protocols/xmpp/connection/stream_management_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/control_policy.dart';
import 'package:resonchat/protocols/xmpp/encryption/encrypted_send.dart';
import 'package:resonchat/protocols/xmpp/encryption/message_security.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/defacto.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_devices.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_incoming.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_mapper.dart';
import 'package:resonchat/protocols/xmpp/inbound/inbound_message.dart';
import 'package:resonchat/protocols/xmpp/media/http_files.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/muc/room_activity.dart';
import 'package:resonchat/protocols/xmpp/muc/room_bookmarks.dart';
import 'package:resonchat/protocols/xmpp/muc/room_lifecycle.dart';
import 'package:resonchat/protocols/xmpp/roster/avatar.dart';
import 'package:resonchat/protocols/xmpp/roster/blocked_inbound.dart';
import 'package:resonchat/protocols/xmpp/roster/blocking.dart';
import 'package:resonchat/protocols/xmpp/roster/entity_time.dart';
import 'package:resonchat/protocols/xmpp/roster/presence_privacy.dart';
import 'package:resonchat/protocols/xmpp/roster/presence_store.dart';
import 'package:resonchat/protocols/xmpp/roster/vcard.dart' as app_vcard;
import 'package:resonchat/protocols/xmpp/roster/vcard4.dart';
import 'package:resonchat/protocols/xmpp/stickers/sticker_inbound.dart';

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

/// A displayed marker, including the verified source of mirrored reads.
class ReadReceipt {
  const ReadReceipt(this.marker, this.batch);
  final ChatMarkerEvent marker;
  final ArchiveBatch? batch;
  JID get from => marker.from;
  String get stanzaId => marker.id;
}

/// The account's durable consumer. Broadcast listeners are observers only;
/// they must not race MAM cursor writes or authorize delivery receipts.
abstract interface class XmppInboundSink {
  /// True only for a newly accepted direct delivery eligible for a receipt.
  Future<bool> storeMessage(InboundMessage message, ArchiveBatch? batch);
  Future<void> storeDelivery(DeliveryReceipt receipt);
  Future<void> storeRead(ReadReceipt receipt);
}

class XmppService
    with RoomBookmarks, RoomLifecycle, OmemoDevices, EncryptedSend {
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
    final entry = await accountDb?.contactsDao.rosterEntry(bare);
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
    this.pqOmemo,
    this.fingerprintTrust,
    this.accountDb,
    this.connectivityManager,
  });

  final Logger _log = Logger('XmppService');

  /// Where our OMEMO device keys are persisted. When null the device is
  /// generated fresh each launch (development fallback only).
  @override
  final OmemoDeviceStore? deviceStore;

  /// PQ OMEMO support. Null disables the PQ track entirely and
  /// leaves the app on standard OMEMO.
  @override
  final PqOmemoManager? pqOmemo;

  /// Per-fingerprint trust (monocles TrustKeys). Null → encrypt to every
  /// reachable device (legacy behaviour).
  @override
  final FingerprintTrustStore? fingerprintTrust;

  /// Per-account storage, absent in standalone protocol tools.
  @override
  final AccountDatabase? accountDb;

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

  /// HTTP PUT/GET + aesgcm on top of registered [HttpFileUploadManager].
  late final HttpFileService httpFiles = HttpFileService(() => _connection);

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
  @override
  bool sendDeliveryReceipts = true;

  /// Send XEP-0333 `<displayed/>` (and advertise `<markable/>` on outbound).
  @override
  bool sendReadReceipts = true;

  /// Conversations `chat_states` — send XEP-0085 typing notifications.
  bool sendTypingNotifications = true;

  XmppInboundSink? inboundSink;
  Future<void> _inboundWrites = Future.value();
  Future<void> get inboundIdle => _inboundWrites;

  // XmppMessaging is short lived. Keep the last marker per conversation
  // here so sending a message or reopening a chat cannot repeat it.
  final _displayed = <(JID, bool), (String, JID?)>{};

  /// Account pulls may not concurrently update the same resume cursor.
  bool _mamCatchingUp = false;
  final _archiveRecovery = ArchiveRecovery();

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
  @override
  int get connectionEpoch => _connectionEpoch;

  /// Completes once the post-login bundle (carbons / MAM disco / PEP) has
  /// finished or timed out. Login itself never waits on it.
  Completer<void>? _streamReady;
  bool _streamLossReported = false;

  /// Allocates a locally-unique origin-id before the row is inserted
  /// (Conversations creates the message UUID first, then sends).
  @override
  String allocateStanzaId() => const Uuid().v4();

  /// Sends a reaction broadcast (XEP-0444).
  ///
  /// In a PQ OMEMO2 conversation the `<reactions/>` element is carried inside
  /// the SCE envelope (monocles `sendOmemo2Packet`); a failure returns false
  /// and never falls back to a plaintext reaction. Every other track keeps
  /// the existing cleartext path for direct chats. Group reactions have not
  /// yet aligned their target/occupant identity with PQ envelopes, so only an
  /// explicit plaintext group reacting to a known plaintext target keeps that
  /// path; protected or unknown group reactions are refused.
  ///
  /// [emojis] is the reactor's complete set. Passing an empty list is how a
  /// reaction is withdrawn, which is why this never merges with what is stored.
  Future<bool> setReactions(
    JID to, {
    required bool isGroup,
    required String targetId,
    required String targetEncMode,
    required List<String> emojis,
    String threadId = '',
    String threadParent = '',
  }) async {
    final connection = this.connection;
    if (connection == null) return false;
    final policy = await controlPolicyFor(to.toBare().toString());
    final group = isGroup || policy?.chat.isGroup == true;
    if (group &&
        groupReactionTransport(policy, targetEncMode: targetEncMode) !=
            ControlEventTransport.plaintext) {
      _log.warning('refusing protected or unknown group reaction to $to');
      return false;
    }
    if (policy != null &&
        !group &&
        plaintextOrPqTransport(policy) == ControlEventTransport.pqOmemo) {
      final sent = await sendPqControlStanza(
        to,
        groupchat: false,
        content: [
          pqContentElement(MessageReactionsData(targetId, emojis).toXML()),
          if (threadId.isNotEmpty)
            pqContentElement(threadNode(id: threadId, parent: threadParent)),
        ],
        hint: MessageProcessingHint.store,
      );
      if (!sent) _log.warning('could not send protected reaction to $to');
      return sent;
    }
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
  /// A plaintext retraction keeps the existing outer stanza. PQ OMEMO2 carries
  /// the retraction inside the SCE envelope; legacy OMEMO encrypts the
  /// fallback body while keeping the XEP-0424 metadata outside. Protected
  /// transports never fall back to plaintext.
  ///
  /// [groupchat] selects `type='groupchat'` and expects [targetId] to be the
  /// room's stanza-id. A 1:1 retraction uses the message `id`.
  ///
  /// Built here rather than through MessageManager for the same reason as
  /// reactions: it must not be wrapped by OMEMO, and its stanza id is
  /// minted locally so an echoed retraction cannot land in the transcript as an
  /// empty bubble.
  Future<bool> retractMessage(
    JID to, {
    required String targetId,
    bool groupchat = false,
    RoomRecipient? privateRecipient,
    RetractionTransport transport = RetractionTransport.plaintext,
  }) async {
    final connection = this.connection;
    if (connection == null ||
        targetId.isEmpty ||
        transport == RetractionTransport.blocked) {
      return false;
    }
    if (privateRecipient != null) {
      if (transport != RetractionTransport.plaintext ||
          groupchat ||
          !privateRecipient.verified ||
          to != privateRecipient.address ||
          await membership.privateRecipient(
                privateRecipient.room,
                privateRecipient.nick,
              ) !=
              privateRecipient ||
          connection != this.connection) {
        return false;
      }
    }
    if (transport == RetractionTransport.pqOmemo) {
      if (privateRecipient != null) return false;
      final sent = await sendPqControlStanza(
        to,
        groupchat: groupchat,
        content: [
          pqContentElement(
            XMLNode.xmlns(
              tag: 'retract',
              xmlns: messageRetractionXmlns,
              attributes: {'id': targetId},
            ),
          ),
          pqContentElement(
            XMLNode.xmlns(
              tag: 'fallback',
              xmlns: fallbackIndicationXmlns,
              attributes: {'for': messageRetractionXmlns},
            ),
          ),
        ],
        hint: MessageProcessingHint.store,
        body: messageRetractionFallback,
      );
      if (!sent) _log.warning('could not retract $targetId for $to');
      return sent;
    }
    if (transport == RetractionTransport.omemo) {
      if (privateRecipient != null) return false;
      List<String>? recipients;
      if (groupchat) {
        final members = await controlRecipientsFor(
          to.toBare().toString(),
          Track.omemo,
          group: true,
        );
        if (members == null || members.isEmpty) return false;
        recipients = members;
      }
      try {
        await connection.sendStanza(
          StanzaDetails(
            Stanza.message(
              to: to.toString(),
              id: allocateStanzaId(),
              type: groupchat ? 'groupchat' : 'chat',
              children: [
                XMLNode.xmlns(
                  tag: 'retract',
                  xmlns: messageRetractionXmlns,
                  attributes: {'id': targetId},
                ),
                XMLNode.xmlns(
                  tag: 'fallback',
                  xmlns: fallbackIndicationXmlns,
                  attributes: {'for': messageRetractionXmlns},
                ),
                XMLNode(tag: 'body', text: messageRetractionFallback),
              ],
            ),
            awaitable: false,
            forceEncryption: true,
            omemoRecipientJids: recipients,
          ),
        );
        return true;
      } catch (e) {
        _log.warning('could not retract $targetId for $to: $e');
        return false;
      }
    }
    try {
      await connection.sendStanza(
        StanzaDetails(
          Stanza.message(
            to: to.toString(),
            id: allocateStanzaId(),
            type: groupchat ? 'groupchat' : 'chat',
            children: [
              ...messageRetractionNodes(targetId),
              if (privateRecipient != null) MucPrivateMessageData.marker(),
            ],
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

  @override
  ConnectionStatus get state => _state;
  Stream<ConnectionStatus> get stateChanges => _stateChanges.stream;
  final _stateChanges = StreamController<ConnectionStatus>.broadcast();

  void _setState(ConnectionStatus next) {
    if (_state == next) return;
    _state = next;
    if (next != ConnectionStatus.connected) {
      clearRoomPreviews();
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

  /// PubSub/PEP manager; null until connected. PQ OMEMO publishes and
  /// fetches its device list and bundles through it.
  @override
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
  @override
  XmppConnection? get connection => _connection;

  /// The XEP-0045 manager, or null before connecting.
  @override
  MUCManager? get muc => _connection?.getManagerById<MUCManager>(mucManager);

  @override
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
  @override
  String? get myJid => _connection?.connectionSettings.jid.toBare().toString();

  Future<void> sendAvailablePresence() => _sendPresence(_presenceManager());

  Future<void> _sendPresence(PresenceManager? manager) async {
    await manager?.sendPresence(
      show: _ownShow,
      status: _ownStatus.isEmpty ? null : _ownStatus,
      clearStatus: _ownStatus.isEmpty,
    );
  }

  void _configurePresence(PresenceManager? manager) {
    manager?.configure(
      show: _ownShow,
      status: _ownStatus.isEmpty ? null : _ownStatus,
      clearStatus: _ownStatus.isEmpty,
    );
  }

  Future<void> _updatePresence() async {
    final manager = _presenceManager();
    _configurePresence(manager);
    if (_shareStatus && _state == ConnectionStatus.connected) {
      await _sendPresence(manager);
    }
  }

  /// Sets and (when connected) broadcasts our RFC 6121 availability.
  Future<void> setOwnPresence(PresenceShow show) {
    _ownShow = show;
    return _updatePresence();
  }

  /// Sets our presence status message and broadcasts it when connected.
  Future<bool> setOwnStatus(String status) async {
    _ownStatus = sanitizeStatusMessage(status);
    await _updatePresence();
    return true;
  }

  PresenceManager? _presenceManager() =>
      connection?.getManagerById<PresenceManager>(presenceManager);

  PresenceManager _subscriptionManager() {
    final manager = _presenceManager();
    if (manager == null || state != ConnectionStatus.connected) {
      throw StateError('Presence service unavailable');
    }
    return manager;
  }

  /// A peer may answer before the outgoing stanza finishes queueing.
  Future<bool> requestSubscription(JID peer) async {
    final jid = peer.toBare();
    final bare = jid.toString();
    final entry = await accountDb?.contactsDao.rosterEntry(bare);
    if (entry?.ask == 'subscribe' ||
        entry?.subscription == 'to' ||
        entry?.subscription == 'both' ||
        blockedJids.contains(bare) ||
        state != ConnectionStatus.connected) {
      return false;
    }
    final manager = _presenceManager();
    if (manager == null || !_pendingOutgoing.add(bare)) return false;
    try {
      await manager.requestSubscription(jid);
    } catch (_) {
      _pendingOutgoing.remove(bare);
      rethrow;
    }
    if (_pendingOutgoing.contains(bare)) {
      await accountDb?.contactsDao.addOutgoingRequest(bare);
    }
    return true;
  }

  Set<String> get pendingOutgoingRequests => Set.unmodifiable(_pendingOutgoing);
  final _pendingOutgoing = <String>{};

  Future<void> cancelSubscription(JID peer) async {
    final jid = peer.toBare();
    // A stale cancel button must not revoke an already granted subscription.
    final entry = await accountDb?.contactsDao.rosterEntry(jid.toString());
    if (entry?.subscription != 'to' && entry?.subscription != 'both') {
      await _subscriptionManager().unsubscribe(jid);
    }
    await _resolveSubscription(jid, outgoing: true);
  }

  Future<void> rejectSubscription(JID peer) async {
    await _subscriptionManager().rejectSubscriptionRequest(peer.toBare());
    await dismissIncomingRequest(peer);
  }

  Future<void> acceptSubscription(JID peer) async {
    final jid = peer.toBare();
    await _subscriptionManager().acceptSubscriptionRequest(jid);
    await dismissIncomingRequest(jid);
    _subscriptionRequests.add(jid);
  }

  /// Requests explicitly approved on this device.
  Stream<JID> get subscriptionRequests => _subscriptionRequests.stream;
  final _subscriptionRequests = StreamController<JID>.broadcast();

  Future<void> applySubscriptionChange(SubscriptionChangedEvent event) =>
      _resolveSubscription(
        event.from,
        outgoing: event.change != SubscriptionChange.unsubscribe,
      );

  Future<void> _resolveSubscription(JID peer, {required bool outgoing}) async {
    final bare = peer.toBare().toString();
    (outgoing ? _pendingOutgoing : _pendingIncoming).remove(bare);
    await accountDb?.contactsDao.resolveRequest(bare, outgoing: outgoing);
  }

  Future<void> receiveSubscriptionRequest(JID peer) async {
    final jid = peer.toBare();
    final bare = jid.toString();
    if (blockedJids.contains(bare)) {
      await rejectSubscription(jid);
      return;
    }
    _pendingIncoming.add(bare);
    await accountDb?.contactsDao.addIncomingRequest(bare);
  }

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
      return await loadHistorySyncSetting(globalDatabase);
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
    final epoch = ++_connectionEpoch;
    await _disconnect(epoch, reconnecting: true);
    if (epoch != _connectionEpoch) return false;
    final ready = Completer<void>();
    _streamReady = ready;
    _streamLossReported = false;
    _carbonsEnabled = false;
    _mamAvailable = false;
    // A previous attempt's classification must not leak into this one.
    lastFailure = null;
    _setState(ConnectionStatus.connecting);

    final db = accountDb;
    final resource = db == null
        ? null
        : _identity.resource(await ClientIdentity.suffix(db));
    // Restore the stream id and counters only. The old in-memory replay
    // queue and its pending callers were released by _disconnect.
    final sm = db == null
        ? null
        : DriftStreamManagementManager(db, requestedResource: resource);
    await sm?.loadState();
    if (epoch != _connectionEpoch) {
      _clearStreamReady(ready);
      return false;
    }

    final connection = _createConnection(jid, password, host, port);
    await _registerManagers(connection, sm, rosterState, bookmarks);
    await _registerNegotiators(connection, resource, sm);
    await _registerFeatures(connection);
    if (epoch != _connectionEpoch) {
      await _closeConnection(connection, reconnecting: true);
      _clearStreamReady(ready);
      return false;
    }
    return _login(connection, epoch, ready);
  }

  XmppConnection _createConnection(
    String jid,
    String password,
    String? host,
    int? port,
  ) {
    // On web, the optional "host" field may be a full wss:// URL (manual
    // override when host-meta is missing). TCP hosts stay unchanged on IO.
    final websocketOverride =
        (host != null && (host.startsWith('wss:') || host.startsWith('ws:')))
        ? host
        : null;
    // AccountConnectionController owns reconnects.
    return XmppConnection(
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
  }

  Future<void> _registerManagers(
    XmppConnection connection,
    DriftStreamManagementManager? sm,
    BaseRosterStateManager? rosterState,
    List<ConferenceBookmark> bookmarks,
  ) async {
    final roster = rosterState ?? TestingRosterStateManager(null, const []);
    _rosterState = roster;
    // A resumed stream can deliver queued stanzas before _login assigns
    // _connection. Bind decryption to this stream, never to the stanza's `to`.
    final bareJid = connection.connectionSettings.jid.toBare().toString();
    final omemoManager = bindOmemo(bareJid);
    final blockedInbound = BlockedInboundManager(() => blockedJids, (from) {
      final jid = from.toBare().toString();
      _log.info('dropped a message from blocked $jid before opening it');
    });
    _carbons = CarbonsManager();
    _pubsub = PubSubManager();
    // A resumed stream can deliver a single bookmark change before any fetch.
    final bookmarkManager = bindBookmarks(bookmarks);
    // Without the PQ callback only the plaintext fallback would be sent.
    final messageManager = MessageManager()
      ..registerMessageSendingCallback(pqSendingCallback)
      ..registerMessageSendingCallback(threadSendingCallback)
      ..registerMessageSendingCallback(stickerSendingCallback);
    await connection.registerManagers([
      ?sm,
      MessageConfirmation(() => sm?.isStreamManagementEnabled() ?? false),
      PresenceManager(),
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
      _InboundPacketClockManager(() => onInboundPacket?.call()),
      RosterManager(roster),
      InBandRegistrationManager(),
      DiscoManager([_discoIdentity]),
      EntityCapabilitiesManager(_identity.capsNode),
      JingleManager(
        () => callsEnabled?.call() == true,
        (from, node) async =>
            identical(connection, _connection) &&
            (await onJingle?.call(from, node) ?? false),
      ),
      _pubsub!,
      bookmarkManager,
      messageManager,
      MessageDeliveryReceiptManager(),
      ChatStateManager(),
      ChatMarkerManager(),
      MessageProcessingHintManager(),
      MessageArchiveManagementManager(),
      _carbons!,
      omemoManager,
      HttpFileUploadManager(),
      OOBManager(),
      // XEP-0447 file-sharing metadata. PQ decrypt injects the encrypted SFS
      // element before message extensions run, so this also covers SFS inside
      // an OMEMO2 SCE envelope.
      SFSManager(),
      EmeManager(),
      UserAvatarManager(),
      NickManager(),
      VCardManager(),
      AnnotationsManager(),
      MUCManager(),
      OccupantIdManager(),
      if (accountDb case final db?)
        RoomActivityManager(
          groupChatState,
          db.roomsDao.recordRoomActivity,
          (jid) => blockedJids.contains(jid),
        ),
      DirectMucInvitationManager(),
      // Reactions, replies and corrections reference stable message IDs.
      StableIdManager(),
      MessageReactionsManager(),
      MessageRepliesManager(),
      StanzaForwardingManager(),
      LanguageTranslationManager(),
      PeerTransManager(),
      ThreadManager(),
      BlockingManager(),
      MessageRetractionManager(),
      MessageModerationManager(),
      LastMessageCorrectionManager(),
      // Handler priority enforces blocking before either decryptor runs.
      blockedInbound,
      bindPqIncoming(bareJid),
      // XEP-0449 sticker marker + XEP-0447 file-sharing metadata. Registered
      // by us rather than moxxmpp's StickersManager, which assumes every
      // sticker carries a `pack` attribute.
      StickerInboundManager(),
    ]);
  }

  Future<void> _registerNegotiators(
    XmppConnection connection,
    String? resource,
    DriftStreamManagementManager? sm,
  ) async {
    await connection.registerFeatureNegotiators([
      StartTlsNegotiator(),
      // Preserve SASL priorities for servers offering multiple mechanisms.
      SaslScramNegotiator(30, '', '', ScramHashType.sha256),
      SaslScramNegotiator(20, '', '', ScramHashType.sha512),
      SaslScramNegotiator(10, '', '', ScramHashType.sha1),
      SaslPlainNegotiator(),
      // RosterManager requires the negotiator even without roster versioning.
      RosterFeatureNegotiator(),
      ResourceBindingNegotiator(resource: resource),
      if (sm != null) StreamManagementNegotiator(),
    ]);
  }

  Future<void> _registerFeatures(XmppConnection connection) async {
    // Configure the initial broadcast before stream setup sends presence.
    _configurePresence(
      connection.getManagerById<PresenceManager>(presenceManager),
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
  }

  Future<bool> _login(
    XmppConnection connection,
    int epoch,
    Completer<void> ready,
  ) async {
    _streamReadyHandled = false;
    _lastStreamResumed = false;
    final eventSub = connection.asBroadcastStream().listen(
      (event) => _onEvent(event, epoch),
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

    final ok = result.isType<bool>() && result.get<bool>();
    if (epoch != _connectionEpoch || !ok) {
      if (epoch == _connectionEpoch) {
        final error = result.isType<XmppError>()
            ? result.get<XmppError>()
            : null;
        lastFailure = error == null
            ? XmppConnectFailure.unknown
            : classifyConnectFailure(error);
        _log.severe('connect failed: $lastFailure ($error)');
      }
      if (identical(_eventsSub, eventSub)) {
        _eventsSub = null;
        await eventSub.cancel();
      }
      if (identical(_pendingConnection, connection)) {
        _pendingConnection = null;
        await _closeConnection(connection, reconnecting: true);
      }
      _clearStreamReady(ready);
      if (epoch == _connectionEpoch) _setState(ConnectionStatus.disconnected);
      return false;
    }

    _pendingConnection = null;
    _connection = connection;
    _setState(ConnectionStatus.connected);
    if (!_streamReadyHandled) {
      final resumed =
          connection
              .getManagerById<StreamManagementManager>(smManager)
              ?.streamResumed ??
          false;
      _lastStreamResumed = resumed;
      _startAfterStreamReady(resumed: resumed);
    }
    return true;
  }

  void _clearStreamReady(Completer<void> ready) {
    if (identical(_streamReady, ready)) _streamReady = null;
    if (!ready.isCompleted) ready.complete();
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
          _archiveRecovery.streamReady(archive);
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
        subscribeOwnPep().timeout(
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

  /// Probes the account archive's explicit MAM feature on the account bare JID
  /// and the server domain; see [discoverAccountMam].
  Future<bool> _isMamAvailable() async {
    final connection = _connection;
    final dm = connection?.getManagerById<DiscoManager>(discoManager);
    if (connection == null || dm == null) return false;
    return discoverAccountMam(
      account: connection.connectionSettings.jid,
      server: connection.connectionSettings.serverJid,
      supportsFeature: dm.supportsFeature,
    );
  }

  /// Resolve against the current stream at the start of each operation.
  MessageArchive? get archive {
    final connection = _connection;
    final epoch = _connectionEpoch;
    final sink = inboundSink;
    final manager = connection?.getManagerById<MessageArchiveManagementManager>(
      mamManager,
    );
    if (connection == null || manager == null) return null;
    return MessageArchive(
      manager,
      connection.connectionSettings.jid,
      accountAvailable: _mamAvailable,
      recovery: _archiveRecovery,
      isCurrent: () =>
          epoch == _connectionEpoch &&
          identical(sink, inboundSink) &&
          identical(connection, _connection) &&
          _state == ConnectionStatus.connected,
      onResult: receiveMessageEvent,
      onReceipts: (batch) =>
          unawaited(_flushPendingReceipts(epoch, batch.receipts)),
    );
  }

  /// Pulls a room archive after join, limited by [HistorySyncSetting].
  ///
  /// Count mode takes the newest N messages. Days mode queries from
  /// now − N days and pages until the archive is done, with no message
  /// ceiling (Gajim). Off does nothing. A private room uses the same
  /// window; there is no unlimited sync.
  @override
  Future<void> catchUpRoomArchive(String roomJid) async {
    final epoch = _connectionEpoch;
    final setting = await _loadHistorySync();
    if (epoch != _connectionEpoch || setting.mode == HistorySyncMode.off) {
      return;
    }
    await archive?.pageHistory(
      setting,
      room: JID.fromString(roomJid),
      now: DateTime.now().toUtc(),
    );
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
    final epoch = _connectionEpoch;
    final setting = await _loadHistorySync();
    if (epoch != _connectionEpoch || _mamCatchingUp) return null;
    if (setting.mode == HistorySyncMode.off) return 0;

    final mam = archive;
    if (mam == null || !mam.accountAvailable) return null;

    final now = DateTime.now().toUtc();
    _mamCatchingUp = true;
    try {
      final run = await mam.pageHistory(
        setting,
        now: now,
        start: start,
        afterId: afterId,
      );
      if (!mam.isCurrent() || run == null) return null;
      await saveCursor?.call(run.lastId, run.throughNow ? now : null);
      return run.count;
    } finally {
      if (epoch == _connectionEpoch) {
        _mamCatchingUp = false;
      }
    }
  }

  /// Sends postponed XEP-0184 receipts after MAM catch-up
  /// (Conversations `MessageArchiveManager.processPostponed`).
  Future<void> _flushPendingReceipts(
    int epoch,
    CatchUpReceipts receipts,
  ) async {
    final pending = receipts.takePending();
    final pacing = BatchPacer();
    for (final rr in pending) {
      await pacing.beforeNext();
      if (epoch != connectionEpoch ||
          !sendDeliveryReceipts ||
          state != ConnectionStatus.connected) {
        break;
      }
      final context = await _receiptContext(rr.to);
      if (context.transport == ControlEventTransport.pqOmemo &&
          !context.trusted) {
        continue;
      }
      await sendDeliveryReceipt(rr.to, rr.id, transport: context.transport);
    }
  }

  Future<({ControlEventTransport transport, bool trusted, bool privateMessage})>
  _receiptContext(JID from) async {
    final bare = from.toBare().toString();
    final chat = await accountDb?.conversationsDao.getChat(bare);
    if (chat?.isGroup == true) {
      // MUC private messages stay on the existing plaintext path: the app
      // never encrypts PM content, and the baseline treats them as private.
      return (
        transport: ControlEventTransport.plaintext,
        trusted: true,
        privateMessage: true,
      );
    }
    final own = myJid;
    final trusted =
        (own != null && bare.toLowerCase() == own.toLowerCase()) ||
        (await accountDb?.conversationsDao.trustedContact(bare) ?? false);
    final policy = await controlPolicyFor(bare);
    return (
      transport: plaintextOrPqTransport(policy),
      trusted: trusted,
      privateMessage: false,
    );
  }

  /// Answers XEP-0184 `<request/>` / XEP-0333 `<markable/>` with
  /// `<received id='…'/>`.
  ///
  /// Matches Conversations `DeliveryReceiptManager.received` and
  /// `MessageGenerator.received`: a `store` hint so the receipt is archived,
  /// and the requested namespaces in one stanza. PQ conversations carry the
  /// elements inside the SCE envelope; the plaintext path is unchanged for
  /// other tracks. Gated by [sendDeliveryReceipts].
  Future<void> sendDeliveryReceipt(
    JID to,
    String id, {
    List<String> namespaces = const [deliveryXmlns],
    String type = 'chat',
    ControlEventTransport transport = ControlEventTransport.plaintext,
  }) async {
    if (!sendDeliveryReceipts ||
        namespaces.isEmpty ||
        state != ConnectionStatus.connected ||
        id.isEmpty ||
        blockedJids.contains(to.toBare().toString()) ||
        transport == ControlEventTransport.blocked) {
      return;
    }
    if (transport == ControlEventTransport.pqOmemo) {
      final content = [
        for (final namespace in namespaces)
          pqContentElement(
            XMLNode.xmlns(
              tag: 'received',
              xmlns: namespace,
              attributes: {'id': id},
            ),
          ),
      ];
      final sent = await sendPqControlStanza(
        to,
        groupchat: type == 'groupchat',
        content: content,
        hint: MessageProcessingHint.store,
      );
      if (!sent) _log.fine('Could not send protected delivery receipt');
      return;
    }
    final connection = this.connection;
    if (connection == null) return;
    try {
      await connection.sendStanza(
        StanzaDetails(
          Stanza.message(
            to: to.toString(),
            type: type,
            children: [
              for (final namespace in namespaces)
                XMLNode.xmlns(
                  tag: 'received',
                  xmlns: namespace,
                  attributes: {'id': id},
                ),
              MessageProcessingHint.store.toXML(),
            ],
          ),
          awaitable: false,
          shouldEncrypt: false,
        ),
      );
    } catch (error) {
      // Both live and archived receipts are best effort during a disconnect.
      _log.fine('Could not send delivery receipt: ${error.runtimeType}');
    }
  }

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

  PqIncomingManager bindPqIncoming(String bareJid) => PqIncomingManager(
    (stanza, timestamp, live) =>
        _decryptIncomingPq(bareJid, stanza, timestamp, live),
    (failure) =>
        _log.warning('inbound PQ message not opened: ${failure.reason}'),
  );

  /// Opens an inbound PQ OMEMO message (monocles `parseOmemo2Chat`).
  Future<PqIncomingResult> _decryptIncomingPq(
    String bareJid,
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
    final pq = pqOmemo;
    if (pq == null) {
      throw StateError('the post-quantum track is not ready');
    }
    final senderBare = await _pqSenderBareJid(stanza);
    if (senderBare == null) {
      throw StateError('OMEMO2 message in anonymous conference, no origin');
    }
    // XEP-0420 §4.5 expected <to>: the room in a MUC, our bare JID for an
    // incoming 1:1 message, the counterpart for a carbon of our own message.
    final own = bareJid.toLowerCase();
    final String expectedTo;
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
      final result = await pq.decrypt(
        payload,
        ownBareJid: own,
        from: senderBare,
        expectedTo: expectedTo,
        stanzaTimestamp: stanzaTimestamp,
        live: live,
        privateNonAnonymousRoom:
            isGroup && membership.isPrivateNonAnonymous(expectedTo),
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

  /// monocles `trustedOrPreviouslyResponded`: a roster contact, ourselves, or
  /// a chat we have sent messages in.
  @override
  Future<bool> trustedOrPreviouslyResponded(String bareJid) async {
    final bare = bareJid.toLowerCase();
    if (bare == myJid?.toLowerCase()) return true;
    final roster = await _rosterState?.loadRosterCache();
    if (roster?.roster.any((i) => i.jid.toLowerCase() == bare) ?? false) {
      return true;
    }
    return await accountDb?.messagesDao.hasSentMessagesTo(bare) ?? false;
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
    // A room may expose the sender only on the stanza's muc#user item even
    // when the occupant roster cache has no (or an anonymous) real JID yet.
    final itemJid = stanza
        .firstTag('x', xmlns: mucUserXmlns)
        ?.firstTag('item')
        ?.attributes['jid']
        ?.toString()
        .trim();
    if (itemJid != null && itemJid.isNotEmpty) {
      try {
        final bare = JID.fromString(itemJid).toBare().toString();
        if (bare.contains('@') && !bare.startsWith('@')) return bare;
      } catch (_) {}
    }
    final state = await groupChatState(from.toBare().toString());
    final nick = from.resource;
    if (nick.isEmpty || state == null) return null;
    final member = state.members[nick];
    final real = member?.realJid;
    if (real == null) return null;
    return real.toBare().toString();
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
        this.state != ConnectionStatus.connected ||
        blockedJids.contains(to.toBare().toString())) {
      return;
    }
    final xmppState = switch (state) {
      TypingState.composing => ChatState.composing,
      TypingState.paused => ChatState.paused,
      // Conversations Config.DEFAULT_CHAT_STATE = Active.
      TypingState.inactive => ChatState.active,
    };
    final policy = await controlPolicyFor(to.toBare().toString());
    if (policy != null &&
        !policy.chat.isGroup &&
        plaintextOrPqTransport(policy) == ControlEventTransport.pqOmemo) {
      final sent = await sendPqControlStanza(
        to,
        groupchat: false,
        content: [pqContentElement(xmppState.toXML())],
        hint: MessageProcessingHint.noStore,
      );
      if (!sent) _log.fine('Could not send protected chat state');
      return;
    }
    final mm = connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null) return;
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
  /// stanza-id or, when absent, the id scoped by [sender].
  ///
  /// [transport] is the conversation's protection decision. A protected or
  /// unknown group session without a usable encrypted path sends nothing
  /// rather than a plaintext `ChatMarkerData`; the caller has already
  /// committed the local read watermark.
  Future<void> sendDisplayedMarker(
    JID to,
    String messageId, {
    bool groupchat = false,
    JID? sender,
    required ControlEventTransport transport,
  }) async {
    if (transport == ControlEventTransport.blocked ||
        !sendReadReceipts ||
        messageId.trim().isEmpty ||
        (sender != null &&
            (!groupchat || !sender.isFull() || !to.bareCompare(sender))) ||
        state != ConnectionStatus.connected ||
        blockedJids.contains(to.toBare().toString())) {
      return;
    }
    final key = (to, groupchat);
    final marker = (messageId, sender);
    if (_displayed[key] == marker) return;
    final epoch = connectionEpoch;
    if (transport == ControlEventTransport.pqOmemo) {
      _displayed[key] = marker;
      final sent = await sendPqControlStanza(
        to,
        groupchat: groupchat,
        content: [
          pqContentElement(
            ChatMarkerData(
              ChatMarker.displayed,
              messageId,
              sender: sender,
            ).toXML(),
          ),
        ],
        hint: MessageProcessingHint.store,
      );
      if (!sent && epoch == connectionEpoch && _displayed[key] == marker) {
        _displayed.remove(key);
      }
      return;
    }
    final mm = connection?.getManagerById<MessageManager>(messageManager);
    if (mm == null) return;
    _displayed[key] = marker;
    try {
      await mm.sendMessage(
        to,
        TypedMap<StanzaHandlerExtension>.fromList([
          ChatMarkerData(ChatMarker.displayed, messageId, sender: sender),
          const MessageProcessingHintData([MessageProcessingHint.store]),
        ]),
        type: groupchat ? 'groupchat' : 'chat',
      );
    } catch (_) {
      if (epoch == connectionEpoch && _displayed[key] == marker) {
        _displayed.remove(key);
      }
      rethrow;
    }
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

  Future<void> disconnect() =>
      _disconnect(++_connectionEpoch, reconnecting: false);

  /// Transport failure or timeout, not a user sign-out.
  Future<void> suspendForReconnect() =>
      _disconnect(++_connectionEpoch, reconnecting: true);

  Future<void> _disconnect(int epoch, {required bool reconnecting}) async {
    // A reconnect always builds a new moxxmpp connection and Stream Management
    // manager; the old manager's in-memory unacked queue cannot move to the
    // new stream. Release pending sends at this ownership boundary instead of
    // replaying them in the app: the row stays visible for explicit retry, and
    // the library is never allowed to resend a second copy.
    interruptPendingSends();
    _displayed.clear();
    if (!reconnecting) _archiveRecovery.clear();
    _mamCatchingUp = false;
    _streamReadyHandled = false;
    // Invalidate in-flight post-login work before tearing down the managers it
    // reads.
    cancelDeviceLoads();
    resetRooms();
    if (_streamReady case final ready?) _clearStreamReady(ready);
    final events = _eventsSub;
    _eventsSub = null;
    final live = _connection;
    _connection = null;
    final pending = _pendingConnection;
    _pendingConnection = null;
    await events?.cancel();
    final closes = <Future<void>>[
      if (live != null) _closeConnection(live, reconnecting: reconnecting),
      if (pending != null && !identical(pending, live))
        _closeConnection(pending, reconnecting: reconnecting),
    ];
    if (closes.isNotEmpty) await Future.wait(closes);
    if (!reconnecting && closes.isEmpty && epoch == _connectionEpoch) {
      // Signing out during retry backoff has no live manager to clear it.
      final db = accountDb;
      if (db != null) await DriftStreamManagementManager.clearStoredState(db);
    }
    if (epoch == _connectionEpoch) _setState(ConnectionStatus.disconnected);
  }

  Future<void> _closeConnection(
    XmppConnection connection, {
    required bool reconnecting,
  }) async {
    try {
      await connection
          .disconnect(preserveResumption: reconnecting)
          .timeout(_socketCloseTimeout);
    } on TimeoutException {
      _log.warning(
        'socket close timed out after ${_socketCloseTimeout.inSeconds}s',
      );
    } catch (e, st) {
      _log.warning('socket close failed (already gone): $e', e, st);
    }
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

  Future<void> _receiveDelivery(JID from, String id) async {
    final receipt = DeliveryReceipt(from: from, stanzaId: id);
    if (!_deliveryReceipts.isClosed) _deliveryReceipts.add(receipt);
    await inboundSink?.storeDelivery(receipt);
  }

  /// Rejects a bare delivery signal aimed at a PQ-protected outgoing message.
  ///
  /// Only authenticated SCE content or our own account proves who produced the
  /// signal. MAM and Carbon only prove how the server forwarded it, so their
  /// wrapper alone is not enough. Plaintext and legacy rows keep their
  /// existing behaviour; only clear PQ row ownership blocks the signal.
  Future<bool> _acceptDeliverySignal(
    JID from,
    String id, {
    required bool authenticated,
  }) async {
    if (authenticated) return true;
    final own = myJid;
    if (own != null &&
        from.toBare().toString().toLowerCase() == own.toLowerCase()) {
      return true;
    }
    final target = await accountDb?.messagesDao.outgoingMarkerTarget(
      from.toBare().toString(),
      id,
    );
    return target == null || !isPqProtectedWire(target.encMode);
  }

  /// Serialize storage and unread state, not stanza routing or outbound I/O.
  /// A failed write fails its MAM page but cannot poison subsequent deliveries.
  Future<void> receiveMessageEvent(XmppEvent event, [ArchiveBatch? batch]) {
    final epoch = _connectionEpoch;
    final write = _inboundWrites.then((_) async {
      if (epoch != _connectionEpoch) return;
      if (batch != null && inboundSink == null && accountDb != null) {
        throw StateError('Archive consumer detached');
      }
      await _dispatchEvent(event, epoch, batch);
    });
    _inboundWrites = write.catchError((Object error) {
      _log.warning('Failed to store incoming event: ${error.runtimeType}');
    });
    return write;
  }

  void _onEvent(XmppEvent event, int epoch) {
    if (epoch != _connectionEpoch) return;
    if (event is MessageEvent ||
        event is ChatMarkerEvent ||
        event is DeliveryReceiptReceivedEvent) {
      unawaited(receiveMessageEvent(event));
    } else {
      unawaited(_dispatchEvent(event, epoch, null));
    }
  }

  Future<void> _dispatchEvent(
    XmppEvent event,
    int epoch,
    ArchiveBatch? batch,
  ) async {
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
      final isCarbon = event.get<CarbonsData>()?.isCarbon ?? false;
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
        roomStableIds: roomStableIds,
        membership: membership,
        archivePurpose: batch?.purpose ?? ArchivePurpose.history,
      );
      // On stream resumption queued stanzas can precede _login assigning the
      // connected socket. Always bind to the stream, never to an inner `to`.
      final account =
          myJid ??
          _pendingConnection?.connectionSettings.jid.toBare().toString();
      if (inbound == null || !inbound.validFor(account)) return;
      _inbound.add(inbound);
      final accepted = await inboundSink?.storeMessage(inbound, batch);
      if (accepted == false ||
          (accepted == null && accountDb != null) ||
          epoch != _connectionEpoch) {
        return;
      }

      // XEP-0184 / XEP-0333: answer `<request/>` and `<markable/>` like
      // Conversations DeliveryReceiptManager. Live → send immediately;
      // account catch-up → postpone XEP-0184 until processPostponed. The
      // markable receipt is new and therefore only goes to a trusted peer;
      // a protected receipt is never downgraded to plaintext.
      final receiptRequested =
          event.get<MessageDeliveryReceiptData>()?.receiptRequested ?? false;
      final markable = event.get<MarkableData>()?.isMarkable ?? false;
      if (sendDeliveryReceipts &&
          (receiptRequested || markable) &&
          event.type != 'groupchat' &&
          event.from.toBare().toString() != account &&
          event.id != null &&
          event.id!.isNotEmpty &&
          !isCarbon &&
          inbound.peerTrans == null) {
        final context = await _receiptContext(event.from);
        final deliveryAllowed =
            receiptRequested &&
            (context.transport != ControlEventTransport.pqOmemo ||
                context.trusted);
        final markableAllowed =
            markable &&
            context.trusted &&
            !context.privateMessage &&
            inbound.archivePurpose == null &&
            mam == null;
        if (inbound.archivePurpose == ArchivePurpose.accountCatchUp) {
          if (deliveryAllowed) batch!.receipts.request(event.from, event.id!);
        } else if (mam == null) {
          final namespaces = <String>[
            if (deliveryAllowed) deliveryXmlns,
            if (markableAllowed) chatMarkersXmlns,
          ];
          if (namespaces.isNotEmpty) {
            unawaited(
              sendDeliveryReceipt(
                event.from,
                event.id!,
                namespaces: namespaces,
                transport: context.transport,
              ),
            );
          }
        }
      }
    } else if (event is ChatMarkerEvent) {
      // XEP-0333: <received/> is delivery; <displayed/> is read
      // (Conversations DisplayedManager / delivery path).
      if (event.type == ChatMarker.displayed) {
        final receipt = ReadReceipt(event, batch);
        if (!_readReceipts.isClosed) {
          _readReceipts.add(receipt);
        }
        await inboundSink?.storeRead(receipt);
      } else if (event.type == ChatMarker.received &&
          event.from.toBare().toString() != myJid &&
          event.messageType != 'groupchat') {
        if (await _acceptDeliverySignal(
          event.from,
          event.id,
          authenticated: event.authenticated,
        )) {
          await _receiveDelivery(event.from, event.id);
        }
      }
    } else if (event is DeliveryReceiptReceivedEvent) {
      if (event.from.toBare().toString() == myJid) {
        if (batch?.purpose == ArchivePurpose.accountCatchUp &&
            event.to != null) {
          batch!.receipts.confirm(event.to!, event.id);
        }
        return;
      }
      if (await _acceptDeliverySignal(
        event.from,
        event.id,
        authenticated: event.authenticated,
      )) {
        await _receiveDelivery(event.from, event.id);
      }
    } else if (handleRoomEvent(event)) {
      return;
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
      unawaited(accountDb?.cacheDao.cacheContactNotes(event.notes));
    } else if (event is BookmarksUpdatedEvent) {
      notifyBookmarksChanged();
    } else if (event is PubSubNotificationEvent) {
      handleDeviceNotification(event);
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
    } else if (event is RosterUpdatedEvent) {
      for (final item in event.modified.followedBy(event.added)) {
        if (omemoPubSub?.failures.restricted(item.jid.toString()) == true) {
          invalidateCapabilities(JID.fromString(item.jid.toString()));
        }
        if (item.subscription == 'to' || item.subscription == 'both') {
          _pendingOutgoing.remove(item.jid);
        }
        if (item.subscription == 'from' || item.subscription == 'both') {
          _pendingIncoming.remove(item.jid);
        }
      }
    } else if (event is SubscriptionRequestReceivedEvent) {
      _handleSubscription(receiveSubscriptionRequest(event.from));
    } else if (event is SubscriptionChangedEvent) {
      _handleSubscription(applySubscriptionChange(event));
    }
  }

  void _handleSubscription(Future<void> operation) {
    unawaited(
      operation.catchError((Object error) {
        _log.warning(
          'Could not apply presence subscription: ${error.runtimeType}',
        );
      }),
    );
  }

  /// The requests awaiting a decision, as of right now.
  ///
  /// Current state rather than a stream of arrivals, so a caller that starts
  /// listening late still sees what it missed.
  Set<String> get pendingIncomingRequests => Set.unmodifiable(_pendingIncoming);
  final _pendingIncoming = <String>{};

  /// A local block also dismisses a request while offline.
  Future<void> dismissIncomingRequest(JID peer) =>
      _resolveSubscription(peer, outgoing: false);

  /// A peer added or removed a device, or republished a bundle. Their PQ
  /// capability may have flipped, so the cached answer must go.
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
