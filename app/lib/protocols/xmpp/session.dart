// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;
import 'package:omemo_pq/omemo_pq.dart' show OmemoPq;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/typing.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/protocols/protocol.dart';
import 'package:resonchat/protocols/xmpp/blog.dart';
import 'package:resonchat/protocols/xmpp/calls.dart';
import 'package:resonchat/protocols/xmpp/chat/sticker_pack_service.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_controller.dart';
import 'package:resonchat/protocols/xmpp/connection/account_connection_state.dart';
import 'package:resonchat/protocols/xmpp/connection/connect_failure.dart';
import 'package:resonchat/protocols/xmpp/connection/connection.dart';
import 'package:resonchat/protocols/xmpp/connection/connectivity_plus_manager.dart';
import 'package:resonchat/protocols/xmpp/contacts.dart';
import 'package:resonchat/protocols/xmpp/conversations.dart';
import 'package:resonchat/protocols/xmpp/encryption/blind_trust_prefs.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/omemo_pubsub.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/device_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pin_store.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_omemo_manager.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/store.dart';
import 'package:resonchat/protocols/xmpp/encryption/trust_store.dart';
import 'package:resonchat/protocols/xmpp/inbound.dart';
import 'package:resonchat/protocols/xmpp/message_store.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/rooms.dart';
import 'package:resonchat/protocols/xmpp/roster/roster_state.dart';
import 'package:resonchat/protocols/xmpp/roster_store.dart';
import 'package:resonchat/protocols/xmpp/timeline.dart';

/// Owns the XMPP connection and protocol services for one account.
class XmppSession implements AccountSession {
  @override
  late final outbox = Outbox(this, db);

  @override
  late final XmppCalls calls;
  XmppSession({
    required this.owner,
    required this.visibility,
    required this.account,
    required this.db,
    required this.xmpp,
  }) : messages = XmppMessageStore(db),
       roster = XmppRosterStore(db) {
    // A bounce can arrive long after the conversation page has closed.
    calls = XmppCalls(this);
    blog = XmppBlog(this);
    subs.add(xmpp.deliveryFailures.listen(_recordFailure));
  }

  final _failures = StreamController<DeliveryFailure>.broadcast();
  Stream<DeliveryFailure> get deliveryFailures => _failures.stream;

  Future<void> _recordFailure(DeliveryFailure failure) async {
    final recorded = await db.markDeliveryFailure(
      failure.from.toBare().toString(),
      failure.stanzaId,
      failure.reason,
    );
    if (recorded && !_failures.isClosed) _failures.add(failure);
  }

  @override
  StoredAccount account;
  final AppDatabase db;
  @override
  late final contacts = XmppContacts(this);
  late final rooms = XmppRooms(this);
  @override
  MessagingService messaging(String id, {SendOptions? options}) =>
      XmppMessaging(
        this,
        id,
        options as XmppSendOptions? ?? const XmppSendOptions(),
      );
  @override
  XmppTimeline timeline(String id) =>
      XmppTimeline(db, xmpp, id, stickers: stickerPacks);
  @override
  late final XmppConversations conversations = XmppConversations(
    account,
    db,
    xmpp,
  );
  final XmppMessageStore messages;
  final XmppRosterStore roster;
  final XmppService xmpp;

  /// XEP-0449 packs and verified sticker source cache for this account.
  late final StickerPackService stickerPacks = StickerPackService(db, xmpp);

  /// XEP-0277 microblog feed, publishing and comments for this account.
  late final XmppBlog blog;

  @override
  Future<void> setSharing(StatusSharing setting, bool enabled) async {
    switch (setting) {
      case StatusSharing.deliveryReceipts:
        xmpp.sendDeliveryReceipts = enabled;
      case StatusSharing.readReceipts:
        xmpp.sendReadReceipts = enabled;
      case StatusSharing.typing:
        xmpp.sendTypingNotifications = enabled;
      case StatusSharing.appInfo:
        await xmpp.setShareAppInfo(enabled);
      case StatusSharing.osInfo:
        xmpp.shareOsInfo = enabled;
      case StatusSharing.timeZone:
        await xmpp.setShareTimeZone(enabled);
      case StatusSharing.presence:
        await xmpp.setShareStatus(enabled);
    }
  }

  int? _readyEpoch;
  bool get outboxReady => _readyEpoch == xmpp.connectionEpoch;
  final List<StreamSubscription<Object?>> subs = [];

  final XmppProtocol owner;
  final ConversationVisibility visibility;
  late final inbound = XmppInbound(this);
  final _updates = StreamController<SessionUpdate>.broadcast();
  @override
  Stream<SessionUpdate> get updates => _updates.stream;

  /// Re-read the effective block list after both local edits and server pushes.
  Future<void> refreshBlockedContacts() async {
    xmpp.blockedJids = await db.blockedJids();
    for (final bare in xmpp.blockedJids) {
      xmpp.presence.remove(bare);
      xmpp.typing.apply(bare.toLowerCase(), TypingState.inactive);
    }
    calls.blocksChanged();
    invalidate(SessionUpdate.blockedContacts);
  }

  void invalidate(SessionUpdate event) {
    if (!_updates.isClosed) _updates.add(event);
  }

  final _changes = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => _changes.stream;
  void changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  void updateAccount(StoredAccount value) => account = value;
  @override
  ConnectionStatus get status => xmpp.state;
  @override
  Future<bool> connect() => owner._connectAndBootstrap(account.id);
  @override
  void requestConnect() => owner._controller.requestConnect(account.id);

  @override
  Future<bool> publishDisplayName(String name) => xmpp.publishDisplayName(name);
  @override
  Future<bool> unregister() async =>
      status == ConnectionStatus.connected && await xmpp.unregisterAccount();

  @override
  Future<void> dispose() async {
    outbox.close();
    await calls.dispose();
    await blog.dispose();
    owner._detach(this);
    for (final sub in subs) {
      await sub.cancel();
    }
    subs.clear();
    await _failures.close();
    await _changes.close();
    await inbound.dispose();
    await _updates.close();
    await xmpp.typing.close();
    await xmpp.disconnect();
  }
}

/// Schedules XMPP connections and associates each account with its live
/// session.
class XmppProtocol implements Protocol {
  static final _initializeCrypto = OmemoPq.init();
  @override
  ProtocolId get id => ProtocolId.xmpp;
  final _sessions = <String, XmppSession>{};
  final _log = Logger('XmppProtocol');
  XmppProtocol({ConnectionWakeScheduler? wakeScheduler}) {
    _connectivity = ConnectivityPlusConnectivityManager();
    _controller = AccountConnectionController(
      connectAccount: _controllerConnect,
      disconnectAccount: _controllerDisconnect,
      sendPing: _controllerPing,
      isEnabled: (id) => _sessions[id]?.account.enabled ?? false,
      accountIds: () => _sessions.keys,
      connectFailureState: _controllerFailureState,
      // Fail closed: a plugin error must not look like "network restored".
      checkNetwork: () => _connectivity.hasConnectionStrict(failOpen: false),
      hasActiveJingleRtpCall: (id) => _sessions[id]?.calls.active ?? false,
      wakeScheduler: wakeScheduler ?? AndroidWakeScheduler(),
    );
  }

  bool _disposed = false;
  late final ConnectivityPlusConnectivityManager _connectivity;
  late final AccountConnectionController _controller;
  StreamSubscription<void>? _routeSub;
  StreamSubscription<void>? _connectivityOnlineSub;
  StreamSubscription<void>? _connectivityOfflineSub;
  StreamSubscription<void>? _connectivityChangedSub;

  @override
  void setForeground(bool foreground) => _controller.setForeground(foreground);

  @override
  Future<void> start() async {
    await _connectivity.start();
    if (_disposed) return;
    _controller.setNetworkAvailable(_connectivity.isOnline);
    _connectivityOnlineSub ??= _connectivity.becameOnline.listen((_) {
      _controller.onConnectivityRestored();
    });
    _connectivityOfflineSub ??= _connectivity.becameOffline.listen((_) {
      _controller.onConnectivityLost();
    });
    // Wi-Fi → cellular: the interface stays "online" but every existing TCP
    // socket is usually gone. Conversations pings on CONNECTIVITY_ACTION, so
    // treat the type change as a connectivity restore for scheduling purposes.
    _connectivityChangedSub ??= _connectivity.networkChanges.listen((_) {
      _controller.onConnectivityRestored();
    });
    _routeSub ??= appNetwork.routeChanges.listen((_) {
      for (final session in _sessions.values) {
        if (session.account.enabled) session.requestConnect();
      }
    });
    _controller.start();
  }

  XmppService _buildXmpp(AppDatabase db, String accountId) {
    late final XmppService xmpp;
    final deviceStore = OmemoDeviceStore.database(accountId, db);
    final omemo2Store = Omemo2DeviceStore.database(accountId, db);
    final fingerprintTrust = FingerprintTrustStore(
      db,
      blindTrustEnabled: loadOmemoBlindTrust,
    );
    final pqOmemo = PqOmemoManager(
      omemoPubSub: () => xmpp.omemoPubSub,
      store: AppOmemo2Store(
        sealed: omemo2Store,
        pins: Omemo2PqPinDatabase(db),
        trust: fingerprintTrust,
      ),
    );
    xmpp = XmppService(
      deviceStore: deviceStore,
      pqOmemo: pqOmemo,
      fingerprintTrust: fingerprintTrust,
      accountDb: db,
      connectivityManager: _connectivity,
    );
    xmpp.membership.onRoster = (room) =>
        db.saveRoomMembers(room.roomJid, encodeRoomMembers(room.occupants));
    return xmpp;
  }

  @override
  Future<XmppSession> openSession(
    StoredAccount account,
    AppDatabase db,
    ConversationVisibility visibility,
  ) async {
    await _initializeCrypto;

    await db.failInterruptedSends();
    final xmpp = _buildXmpp(db, account.id);
    xmpp.membership.restore(await db.roomMemberBlobs());
    final session = XmppSession(
      owner: this,
      visibility: visibility,
      account: account,
      db: db,
      xmpp: xmpp,
    );
    try {
      await session.inbound.bind();
    } catch (_) {
      await session.dispose();
      rethrow;
    }
    session.subs.add(
      session.xmpp.bookmarksChanges.listen((_) {
        unawaited(session.rooms.syncBookmarks());
      }),
    );
    // TCP drop flips xmpp.state; controller reconnects — keep hub/UI in sync.
    session.subs.add(
      session.xmpp.stateChanges.listen((_) {
        session.calls.availabilityChanged();
        session.changed();
      }),
    );
    xmpp.onInboundPacket = () => _controller.notifyPacketReceived(account.id);
    xmpp.onStreamLost = (failure) {
      final state = failure == null
          ? AccountConnectionState.offline
          : accountStateFromConnectFailure(failure);
      _controller.onConnectionLost(account.id, state);
      session.changed();
    };
    _sessions[account.id] = session;
    return session;
  }

  Future<bool> _controllerConnect(String accountId) async {
    // AccountConnectionController owns the state transition and retry
    // decision. Keeping this path from writing "connecting"/"online" itself is
    // what makes a late result after a timeout inert.
    return _connectAndBootstrap(accountId, manageControllerState: false);
  }

  AccountConnectionState _controllerFailureState(String accountId) {
    final failure = _sessions[accountId]?.xmpp.lastFailure;
    return failure == null
        ? AccountConnectionState.unreachable
        : accountStateFromConnectFailure(failure);
  }

  Future<void> _controllerDisconnect(String accountId) async {
    final session = _sessions[accountId];
    if (session == null) return;
    try {
      await session.xmpp.disconnect();
    } catch (e) {
      _log.fine('controller disconnect $accountId: $e');
    }
  }

  Future<bool> _controllerPing(String accountId) async {
    final session = _sessions[accountId];
    if (session == null) return false;
    return session.xmpp.sendLivenessPing();
  }

  Future<bool> _connectSession(
    String accountId, {
    bool manageControllerState = true,
  }) async {
    final session = _sessions[accountId];
    if (session == null) return false;
    final a = session.account.config as XmppConfig;
    if (manageControllerState) {
      _controller.setState(accountId, AccountConnectionState.connecting);
    }
    // RFC 6121 availability for the initial presence broadcast.
    final showWire = await session.db.ownPresenceShowWire();
    await session.xmpp.setOwnPresence(PresenceShow.parse(showWire));
    lastConnectFailure = null;
    final ok = await session.xmpp.connect(
      jid: a.jid,
      password: a.password,
      host: a.host,
      rosterState: DriftRosterStateManager(session.db),
      bookmarks: await session.roster.loadConferenceBookmarks(),
    );
    if (!ok) {
      lastConnectFailure = session.xmpp.lastFailure;
      _log.warning('connect failed for ${a.jid}: ${session.xmpp.lastFailure}');
      // The controller path classifies through _controllerFailureState after
      // the future returns; direct callers (add account / password change)
      // still need the state and retry clock moved here.
      if (manageControllerState) {
        _controller.onConnectionLost(
          accountId,
          _controllerFailureState(accountId),
          incrementAttempt: true,
        );
      }
      session.changed();
      return false;
    }
    if (manageControllerState) {
      _controller.setState(accountId, AccountConnectionState.online);
    }
    _configureOmemoPubSub(session);
    session.changed();

    return true;
  }

  Future<bool> _connectAndBootstrap(
    String accountId, {
    bool manageControllerState = true,
  }) async {
    final ok = await _connectSession(
      accountId,
      manageControllerState: manageControllerState,
    );
    if (!ok) return false;
    final session = _sessions[accountId];
    if (session == null) return false;
    // Bootstrap is *not* part of being logged in. It is a roster fetch, two
    // OMEMO bundle publishes, a bookmarks fetch, one MUC join per autojoin
    // room (20 s timeout each) and up to 15 serial MAM pages — all of which
    // used to sit between "authenticated" and the login spinner stopping.
    // Run it behind the session, exactly like the cold-start path
    // ([connectAll]) already does, and report completion on the session
    // ticks the UI already listens to.
    unawaited(_bootstrapInBackground(session));
    return true;
  }

  /// Runs [bootstrapSession] off the login path and surfaces its completion.
  ///
  /// [bootstrapSession] already swallows and logs its own failures, so this
  /// only has to make sure listeners hear about the finished state.
  Future<void> _bootstrapInBackground(XmppSession session) async {
    final epoch = session.xmpp.connectionEpoch;
    try {
      final ready = await session.xmpp.waitForStreamReady();
      if (epoch != session.xmpp.connectionEpoch) return;
      if (!ready) {
        _log.fine(
          'stream-ready bundle timed out for ${session.account.userId}; '
          'bootstrapping anyway',
        );
      }
      await bootstrapSession(session);
    } finally {
      if (epoch == session.xmpp.connectionEpoch) {
        session._readyEpoch = epoch;
        session.changed();
      }
    }
  }

  /// Roster / OMEMO / bookmarks / MUC rejoin / MAM catch-up after a successful login.
  ///
  /// Cold start used to skip this (only the login page ran it), leaving
  /// sessions "connected" without an OMEMO device — encrypted sends fail.
  Future<void> bootstrapSession(XmppSession session) async {
    final xmpp = session.xmpp;
    final db = session.db;
    final label = session.account.userId;
    final epoch = xmpp.connectionEpoch;
    try {
      // A resumed stream keeps the roster and bookmarks. The new MUC
      // manager still needs to recover local room membership.
      //
      // Crypto stacks are NOT skipped on resume. Classic OMEMO can lazy-load
      // via the encrypt hook; PQ OMEMO cannot — `_session` stays null until
      // [initialisePqOmemo], so a resume-only cold start never publishes
      // `urn:monocles:omemo-pq:1:devices` and peers report pqOmemoUnavailable.
      // Both ensures use publish-if-needed (no PEP write when already current).
      final resumed = xmpp.lastStreamResumed;
      await xmpp.ensureOmemoDevice();
      if (epoch != xmpp.connectionEpoch) return;
      await xmpp.replenishPrekeys();
      if (epoch != xmpp.connectionEpoch) return;
      final pqOk = await xmpp.initialisePqOmemo();
      if (epoch != xmpp.connectionEpoch) return;
      if (!pqOk) {
        _log.warning(
          'PQ OMEMO init/publish failed for $label '
          '(peers will see no PQ devices)',
        );
      }
      if (!resumed) {
        final items = await xmpp.requestRoster();
        if (epoch != xmpp.connectionEpoch) return;
        await xmpp.fetchBookmarks();
        if (epoch != xmpp.connectionEpoch) return;
        final knownRoomJids = await db.groupChatJids();
        for (final item in items) {
          if (epoch != xmpp.connectionEpoch) return;
          // Never materialise a MUC as a 1:1 chat row from the roster.
          if (knownRoomJids.contains(item.jid) ||
              xmpp.conferenceBookmark(item.jid) != null) {
            await xmpp.removeFromRosterIfPresent(item.jid);
            continue;
          }
          await db.upsertChat(item.jid, title: item.name ?? item.jid);
        }
        if (epoch != xmpp.connectionEpoch) return;
        await session.rooms.syncBookmarks(onLogin: true);
      } else {
        await session.rooms.resumeRooms();
      }
      final afterId = await db.metaValue(XmppService.mamCatchupIdKey);
      final startRaw = await db.metaValue(XmppService.mamCatchupTsKey);
      // Only a completed archive query can establish a time boundary. Live
      // messages and room history can arrive before the first account sync.
      final start = startRaw == null ? null : DateTime.tryParse(startRaw);
      if (epoch != xmpp.connectionEpoch) return;
      await xmpp.catchUpHistory(
        afterId: afterId,
        start: start,
        saveCursor: (id, ts) => db.transaction(() async {
          if (epoch != xmpp.connectionEpoch) return;
          if (id != null && id.isNotEmpty) {
            await db.setMetaValue(XmppService.mamCatchupIdKey, id);
          } else {
            await db.deleteMetaValue(XmppService.mamCatchupIdKey);
          }
          if (ts != null) {
            await db.setMetaValue(
              XmppService.mamCatchupTsKey,
              ts.toUtc().toIso8601String(),
            );
          }
        }),
      );
    } catch (e, st) {
      _log.severe('bootstrap failed for $label: $e', e, st);
    }
  }

  void _configureOmemoPubSub(XmppSession session) {
    final xmpp = session.xmpp;
    final pubsub = xmpp.pubsub;
    if (pubsub == null) return;
    final omemoPubSub = OmemoPubSub(pubsub);
    omemoPubSub.omemoDeviceMemory = PublishedDeviceMemory(
      load: session.db.publishedOmemoDeviceIds,
      save: session.db.savePublishedOmemoDeviceIds,
    );
    omemoPubSub.pqDeviceMemory = PublishedDeviceMemory(
      load: session.db.publishedPqDeviceIds,
      save: session.db.savePublishedPqDeviceIds,
    );
    xmpp.attachOmemoPubSub(omemoPubSub);
  }

  /// Last failure from [addAndConnect], if any. The UI renders it in its own
  /// (localized) words — see `connectFailureLabel`.
  XmppConnectFailure? lastConnectFailure;

  void _detach(XmppSession session) {
    final id = session.account.id;
    if (!identical(_sessions[id], session)) return;
    _controller.removeAccount(id);
    _sessions.remove(id);
  }

  @override
  void dispose() {
    _disposed = true;
    // Stop the reconnect clock and connectivity listeners before closing the
    // databases: a late connect callback must never touch a disposed session.
    unawaited(_routeSub?.cancel());
    _controller.dispose();
    unawaited(_connectivityOnlineSub?.cancel());
    unawaited(_connectivityOfflineSub?.cancel());
    unawaited(_connectivityChangedSub?.cancel());
    _connectivityOnlineSub = null;
    _connectivityOfflineSub = null;
    _connectivityChangedSub = null;
    _connectivity.dispose();
  }
}

extension XmppAccounts on AccountHub {
  XmppProtocol get xmppProtocol => protocol(ProtocolId.xmpp) as XmppProtocol;
  Iterable<XmppSession> get xmppSessions => sessions.whereType<XmppSession>();
  XmppSession? xmppSession(String id) {
    final value = session(id);
    return value is XmppSession ? value : null;
  }

  XmppSession? get firstXmppSession => xmppSessions.firstOrNull;

  Future<bool> changeAccountPassword(String id, String password) async {
    final active = xmppSession(id);
    if (active == null || active.status != ConnectionStatus.connected) {
      return false;
    }
    if (!await active.xmpp.changePassword(password)) return false;
    final config = active.account.config as XmppConfig;
    await updateAccount(
      id,
      config: XmppConfig(config.jid, password, config.host),
    );
    if (identical(active, xmppSession(id))) await active.connect();
    return true;
  }
}
