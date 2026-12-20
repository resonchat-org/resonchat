// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:http/http.dart' as http;
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/notify_policy.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/protocols/matrix/auto_reply.dart';
import 'package:resonchat/protocols/matrix/blocks.dart';
import 'package:resonchat/protocols/matrix/calls.dart';
import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/contacts.dart';
import 'package:resonchat/protocols/matrix/conversations.dart';
import 'package:resonchat/protocols/matrix/login_failure.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';
import 'package:resonchat/protocols/matrix/store.dart';
import 'package:resonchat/protocols/matrix/timeline.dart';
import 'package:resonchat/protocols/protocol.dart';

class MatrixProtocol implements Protocol {
  static Future<void>? _crypto;
  @override
  ProtocolId get id => ProtocolId.matrix;
  @override
  Future<MatrixSession> openSession(
    StoredAccount account,
    AppDatabase db,
    ConversationVisibility visibility,
  ) async {
    try {
      await (_crypto ??= vod.init(wasmPath: './vodozemac/'));
    } catch (e, stack) {
      _crypto = null;
      throw MatrixLoginFailure.device.classify(e, stack);
    }
    final readReceipts = await appPrefs.sendReadReceiptsEnabled();
    final typing = await appPrefs.sendChatStatesEnabled();
    // The session owns this client. AppNetwork rotates the underlying pool
    // on proxy changes without discarding the SDK session or its sync token.
    final network = appNetwork.createHttpClient();
    final store = DriftMatrixStore(db);
    final client = mx.Client(
      account.id,
      database: mx.MatrixSdkDatabase(account.id, store),
      httpClient: network,
      importantStateEvents: {MatrixRtcCallMember.eventType},
      receiptsPublicByDefault: readReceipts,
      verificationMethods: {
        KeyVerificationMethod.emoji,
        KeyVerificationMethod.numbers,
      },
    );
    return MatrixSession(account, client, network, store, visibility)
      ..sendTypingNotifications = typing;
  }

  @override
  Future<void> start() async {}
  @override
  void setForeground(bool foreground) {}
  @override
  void dispose() {}
}

class MatrixSession implements AccountSession {
  @override
  late final MatrixCalls calls;
  MatrixSession(
    this.account,
    this.client,
    this.network,
    this.store,
    this.visibility,
  ) {
    calls = MatrixCalls(this);
    _subs.add(client.onNotification.stream.listen(_notify));
    final replies = MatrixAutoReply(this);
    _subs.add(client.onTimelineEvent.stream.listen(replies.onTimeline));
    _subs.add(
      client.onDecryptedTimelineEvent.stream.listen(replies.onDecrypted),
    );
    _subs.add(
      client.onLoginStateChanged.stream.listen((state) {
        if (state != mx.LoginState.loggedIn) {
          if (_connecting != null && state == mx.LoginState.loggedOut) return;
          _status(ConnectionStatus.disconnected);
          refresh();
        }
      }, onError: (Object error) => _status(ConnectionStatus.disconnected)),
    );
    _subs.add(
      client.onSync.stream.listen((sync) {
        _status(ConnectionStatus.connected);
        if (sync.accountData?.any((e) => e.type == MatrixBlocks.type) == true) {
          blocks.synced();
        } else if (sync.rooms != null || sync.accountData != null) {
          refresh();
        }
      }),
    );
    _subs.add(
      client.onSyncStatus.stream.listen((e) {
        if (e.status == mx.SyncStatus.error) {
          _status(ConnectionStatus.disconnected);
        } else if (e.status == mx.SyncStatus.waitingForResponse &&
            status == ConnectionStatus.disconnected) {
          _status(ConnectionStatus.connecting);
        }
      }),
    );
    _subs.add(client.onKeyVerificationRequest.stream.listen(trackVerification));
  }
  @override
  StoredAccount account;
  final mx.Client client;
  final http.Client network;
  final DriftMatrixStore store;
  final ConversationVisibility visibility;

  void _notify(mx.Event event) {
    if (event.type.startsWith('m.call.') ||
        event.isRtcNotificationEvent ||
        isRtcDecline(event.type)) {
      return;
    }
    if (closed ||
        blocks.contains(event.senderId) ||
        isVerificationEvent(event) ||
        event.senderId == client.userID ||
        event.redacted) {
      return;
    }
    final room = event.room;
    final key = ChatRef(accountId: account.id, conversationId: room.id).key;
    final decision = decide(
      NotifyPolicy(
        sender: NotifyIdentity(jid: event.senderId, nickname: event.senderId),
        me: NotifyIdentity(jid: account.userId, nickname: account.userId),
        isGroup: !room.isDirectChat,
        body: matrixBody(event),
        undecryptable: event.type == mx.EventTypes.Encrypted,
        appInForeground: visibility.foreground,
        reading: visibility.isReading(key),
      ),
    );
    if (decision.notificationBody case final body?) {
      unawaited(
        AppNotifications.instance.post(
          accountId: account.id,
          chatJid: room.id,
          title: rooms.displayName(room),
          body: body,
        ),
      );
    }
  }

  final _requests = <KeyVerification>[];
  Iterable<KeyVerification> get pendingVerifications => _requests.where(
    (v) =>
        !blocks.contains(v.userId) &&
        v.state != KeyVerificationState.done &&
        v.state != KeyVerificationState.error,
  );

  void trackVerification(KeyVerification request) {
    if (closed || _requests.contains(request)) return;
    _requests.add(request);
    void update() {
      if (request.state == KeyVerificationState.done ||
          request.state == KeyVerificationState.error) {
        request.onUpdate = null;
        _requests.remove(request);
      }
      refresh();
    }

    request.onUpdate = update;
    update();
  }

  final _subs = <StreamSubscription<dynamic>>[];
  final _refresh = StreamController<void>.broadcast();
  final _changes = StreamController<void>.broadcast();
  bool sendTypingNotifications = true;
  bool closed = false;
  @override
  ConnectionStatus status = ConnectionStatus.disconnected;
  @override
  Stream<void> get changes => _changes.stream;
  Stream<void> get roomChanges => _refresh.stream;
  late final MatrixRooms rooms = MatrixRooms(this);
  @override
  late final MatrixConversations conversations = MatrixConversations(this);
  @override
  late final MatrixContacts contacts = MatrixContacts(this);
  mx.Room? room(String id) => client.getRoomById(mx.RoomId(id));
  final _timelines = <String, MatrixTimeline>{};
  @override
  MatrixTimeline timeline(String id) =>
      _timelines.putIfAbsent(id, () => MatrixTimeline(this, id));

  final _messaging = <String, MatrixMessaging>{};
  @override
  MatrixMessaging messaging(String id, {SendOptions? options}) =>
      _messaging.putIfAbsent(id, () => MatrixMessaging(this, id));
  @override
  void updateAccount(StoredAccount value) => account = value;
  void _status(ConnectionStatus next) {
    if (closed || status == next) return;
    status = next;
    calls.availabilityChanged();
    _changes.add(null);
  }

  @override
  Stream<SessionUpdate> get updates => client.onTimelineEvent.stream
      .where(
        (event) =>
            event.type == mx.EventTypes.Reaction ||
            event.type == mx.EventTypes.Redaction,
      )
      .map((_) => SessionUpdate.reactions);

  late final blocks = MatrixBlocks(this);
  void refreshBlocks() {
    calls.blocksChanged();
    for (final timeline in _timelines.values) {
      timeline.refresh();
    }
    refresh();
  }

  void refresh() {
    if (closed) return;
    _refresh.add(null);
  }

  @override
  void requestConnect() {
    // Background restoration has no login form to receive the failure.
    unawaited(connect().onError<MatrixLoginException>((_, _) => false));
  }

  Future<bool>? _connecting;

  bool _checkDevice() {
    if (!client.isLogged()) return false;
    if (client.userID != account.userId) throw MatrixLoginFailure.wrongAccount;
    if (!client.encryptionEnabled) throw MatrixLoginFailure.device;
    return true;
  }

  @override
  Future<bool> connect() {
    if (closed) return Future.value(false);
    return _connecting ??= _connect().whenComplete(() => _connecting = null);
  }

  Future<bool> _connect() async {
    var step = MatrixLoginFailure.session;
    void trackInit(mx.InitState state) {
      step = switch (state) {
        mx.InitState.settingUpEncryption => MatrixLoginFailure.device,
        mx.InitState.waitingForFirstSync => MatrixLoginFailure.sync,
        mx.InitState.error => step,
        _ => MatrixLoginFailure.session,
      };
    }

    try {
      if (client.isLogged()) {
        if (!client.syncPending) client.backgroundSync = true;
        return _checkDevice();
      }
      _status(ConnectionStatus.connecting);
      final config = account.config as MatrixConfig;
      await conversations.restorePreferences();
      if (closed) return false;
      // Start /sync while the SDK loads the local cache. Its sync transaction
      // waits for these same reads. Keep them inside the session lifetime.
      await client.init(
        waitForFirstSync: false,
        waitUntilLoadCompletedLoaded: false,
        onInitStateChanged: trackInit,
      );
      await Future.wait([
        ?client.roomsLoading,
        ?client.accountDataLoading,
        ?client.userDeviceKeysLoading,
      ]);
      if (closed) return false;
      if (!client.isLogged() && config.password != null) {
        step = MatrixLoginFailure.discovery;
        await client.checkHomeserver(
          config.server,
          // Password login does not use the optional OIDC metadata endpoint.
          fetchAuthMetadata: false,
          checkWellKnown: config.serverOverride == null,
        );
        if (closed) return false;
        if (client.homeserver?.scheme != 'https') {
          throw MatrixLoginFailure.insecure;
        }
        step = MatrixLoginFailure.login;
        await client.login(
          mx.LoginType.mLoginPassword,
          identifier: mx.AuthenticationUserIdentifier(user: config.userId),
          password: config.password,
          initialDeviceDisplayName: 'ResonChat',
          onInitStateChanged: trackInit,
        );
      }
      if (closed || !_checkDevice()) {
        _status(ConnectionStatus.disconnected);
        return false;
      }
      // The local device is ready. Only onSync proves network connectivity.
      refresh();
      return true;
    } catch (e, stack) {
      if (closed) return false;
      _status(ConnectionStatus.disconnected);
      throw step.classify(e, stack);
    }
  }

  @override
  Future<void> dispose() async {
    closed = true;
    await calls.dispose();
    for (final request in _requests) {
      request.onUpdate = null;
    }
    _requests.clear();
    for (final sub in _subs) {
      await sub.cancel();
    }
    for (final timeline in _timelines.values) {
      timeline.close();
    }
    client.backgroundSync = false;
    network.close();
    await _connecting;
    await client.dispose();
    await _refresh.close();
    await _changes.close();
  }

  @override
  Future<bool> unregister() async => false;
  @override
  Future<bool> publishDisplayName(String name) async {
    await client.setProfileField(client.userID!, 'displayname', {
      'displayname': name,
    });
    return true;
  }
}
