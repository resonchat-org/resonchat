// MatrixRTC signalling and LiveKit key handling adapted from FluffyChat.
// SPDX-FileCopyrightText: 2019-Present Christian Kußowski and FluffyChat contributors
//
// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:matrix/matrix.dart' as mx;
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/platform/webrtc/conference.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/rtc/call_keys_event_content.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';
import 'package:resonchat/protocols/matrix/rtc/participants.dart';
import 'package:resonchat/protocols/matrix/session.dart';

bool transientRtcError(Object error) {
  if (error is TimeoutException || error is http.ClientException) return true;
  if (error is! mx.MatrixException) return false;
  final code = error.response?.statusCode;
  return error.errcode == 'M_LIMIT_EXCEEDED' ||
      code == 408 ||
      code == 429 ||
      (code != null && code >= 500);
}

/// Coordinates MatrixRTC room membership and LiveKit media for one account.
class MatrixCalls extends AccountCalls {
  MatrixCalls(this.session) : super(session.account) {
    _subs.add(
      session.client.onRoomState.stream.listen((event) {
        if (calls.enabled &&
            (event.state.type == MatrixRtcCallMember.eventType ||
                event.state.type == mx.EventTypes.RoomPowerLevels)) {
          calls.refreshEntries();
        }
      }),
    );
    _subs.add(session.client.onTimelineEvent.stream.listen(_timeline));
    _subs.add(session.client.onDecryptedTimelineEvent.stream.listen(_timeline));
  }
  final MatrixSession session;

  void blocksChanged() {
    final current = calls.current;
    if (current is _MatrixCall && current.service == this && current.live) {
      if (!current.group && session.blocks.contains(current.peer)) {
        unawaited(current.hangUp());
      } else if (current.group && current._joined) {
        current._maintain(current._share);
      }
    }
    availabilityChanged();
  }

  final _subs = <StreamSubscription<dynamic>>[];
  final _seen = <String>{};

  @override
  bool get supportsVideo => true;

  @override
  bool ongoing(String conversationId) =>
      canCall(conversationId) &&
      session
          .room(conversationId)!
          .getActiveMatrixRtcMembers()
          .any(
            (m) =>
                m.senderId != session.client.userID &&
                !session.blocks.contains(m.senderId),
          );

  @override
  bool canCall(String conversationId) =>
      calls.enabled && canCallWhenEnabled(conversationId);

  @override
  bool canCallWhenEnabled(String conversationId) {
    if (disposed) return false;
    final room = session.room(conversationId);
    if (room == null ||
        room.membership != mx.Membership.join ||
        room.isSpace ||
        room.isExtinct ||
        !room.client.encryptionEnabled ||
        !room.canChangeStateEvent(MatrixRtcCallMember.eventType)) {
      return false;
    }
    final peer = room.directChatMatrixID;
    return peer == null ||
        (!session.blocks.contains(peer) && isMatrixDirectPeer(room, peer));
  }

  void _timeline(mx.Event event) {
    if (!calls.enabled || disposed || event.redacted) return;
    if (isRtcDecline(event.type)) {
      final current = calls.current;
      if (current is _MatrixCall &&
          current.service == this &&
          current.room == event.room.id &&
          !current.group &&
          (current.state == CallState.incoming ||
              current.state == CallState.ringing) &&
          event.senderId ==
              (current.incoming ? session.client.userID : current.peer) &&
          declinesNotification(event.content, current.notificationId)) {
        unawaited(
          current.end(
            current.incoming ? CallEndReason.elsewhere : CallEndReason.rejected,
            signal: false,
          ),
        );
      }
      return;
    }
    if (!calls.available ||
        !event.isRtcNotificationEvent ||
        event.room.pushRuleState == mx.PushRuleState.dontNotify ||
        event.originServerTs.isBefore(calls.since) ||
        event.senderId != event.room.directChatMatrixID ||
        !canCall(event.room.id)) {
      return;
    }
    final notification = event.tryParseRtcNotificationContent();
    if (notification == null ||
        notification.notificationType != mx.RtcNotificationType.ring ||
        !notification.shouldNotifyUser(
          event: event,
          currentUserId: session.client.userID!,
        ) ||
        !_seen.add(event.eventId)) {
      return;
    }
    if (_seen.length > 128) _seen.remove(_seen.first);
    final members = event.room.getActiveMatrixRtcMembers();
    if (members.any((m) => m.senderId == session.client.userID) ||
        !members.any((m) => m.senderId == event.senderId)) {
      return;
    }
    final call = _MatrixCall(this, event.room, event.eventId, true)
      ..notificationId = event.eventId
      ..video =
          event.content['m.call.intent'] == 'video' ||
          members.any(
            (m) =>
                m.senderId == event.senderId &&
                m.callIntent == MatrixRtcCallIntent.video,
          );
    if (claim(call)) {
      call.watch();
      call.expiry = Timer(
        notification
            .getEffectiveTimestamp(event.originServerTs)
            .add(notification.cappedLifetime)
            .difference(DateTime.now()),
        () {
          if (call.state == CallState.incoming) {
            unawaited(call.end(CallEndReason.timeout));
          }
        },
      );
    }
  }

  @override
  Future<CallSession> startCall(
    String conversationId, {
    bool video = false,
  }) async {
    if (!canCall(conversationId)) throw StateError('Unavailable');
    final call = _MatrixCall(
      this,
      session.room(conversationId)!,
      session.client.generateUniqueTransactionId(),
      false,
    )..video = video;
    if (!claim(call)) throw StateError('Busy');
    call.watch();
    await call.guarded(call.answer);
    return call;
  }

  @override
  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    await super.dispose();
  }
}

class _MatrixCall extends WebRtcCall implements Conference {
  _MatrixCall(this.service, this.chat, String id, bool incoming)
    : group = !chat.isDirectChat,
      super(
        service.account,
        chat.id,
        chat.directChatMatrixID ?? chat.getLocalizedDisplayname(),
        id,
        incoming,
      );

  @override
  final bool group;

  String? notificationId;
  final MatrixCalls service;
  final mx.Room chat;
  mx.Client get client => chat.client;
  String get own => '${client.userID}:${client.deviceID}';
  final _subs = <StreamSubscription<dynamic>>[];
  final _membership = Lock();
  final _keys = Lock();
  lk.Room? _room;
  lk.BaseKeyProvider? _provider;
  Timer? expiry, _refresh, _expirySweep;
  Object? _restoring;
  bool _joined = false, _sawPeer = false, _published = false;
  final _sent = <String>{};
  final _received = <String>{};
  late Uint8List _key;
  int _index = 0;
  final _pending = <String, mx.ToDeviceEvent>{};
  final _subscribing = <String>{};
  final _camera = Lock();
  bool _front = true;
  bool _background = false;

  Map<String, MatrixRtcCallMember> get recipients => callRecipients(
    chat.getActiveMatrixRtcMembers(),
    own: own,
    directPeer: group ? null : peer,
    allowed: (user) =>
        !service.session.blocks.contains(user) &&
        (!group ||
            chat
                    .getState(mx.EventTypes.RoomMember, user)
                    ?.content['membership'] ==
                'join'),
  );
  Iterable<MatrixRtcCallMember> get members => recipients.values;

  Future<void> _rotate() async {
    final random = Random.secure();
    _key = Uint8List.fromList(List.generate(16, (_) => random.nextInt(256)));
    await _provider!.setRawKey(_key, participantId: own, keyIndex: _index);
    check();
    await _room?.e2eeManager?.setKeyIndex(_index, participantIdentity: own);
    _sent.clear();
  }

  void watch() {
    _sawPeer = members.isNotEmpty;
    _subs.add(
      client.onSync.stream.listen((sync) {
        if (!live) return;
        if (!service.canCall(room) ||
            group == chat.isDirectChat ||
            (!group && chat.directChatMatrixID != peer)) {
          unawaited(hangUp());
          return;
        }
        final update = sync.rooms?.join?[room];
        final changed =
            sync.accountData?.any((e) => e.type == 'm.ignored_user_list') ==
                true ||
            [...?update?.timeline?.events, ...?update?.state].any(
              (e) =>
                  e.type == MatrixRtcCallMember.eventType ||
                  e.type == mx.EventTypes.RoomMember,
            );
        if (!changed) return;
        if (state == CallState.incoming &&
            chat.getActiveMatrixRtcMembers().any(
              (m) => m.senderId == client.userID,
            )) {
          unawaited(end(CallEndReason.elsewhere));
        } else if (!group && members.isEmpty && _sawPeer) {
          unawaited(hangUp());
        } else {
          _sawPeer = members.isNotEmpty;
          if (_joined) _maintain(_share);
        }
      }),
    );
  }

  // A homeserver outage does not imply a failed SFU connection. Only retry
  // maintenance for an existing call, never the initial join or an invitation.
  void _maintain(Future<void> Function() action, {bool renewal = false}) {
    unawaited(
      guarded(() async {
        try {
          await action();
        } catch (error) {
          if (!live) return;
          if (!_published || !transientRtcError(error)) rethrow;
          if (renewal) _renewalPending = true;
          // The next membership sweep retries key distribution and renewal.
        }
      }),
    );
  }

  bool _renewalPending = false;

  Future<void> _share() => _keys.synchronized(() async {
    check();
    final active = recipients;
    final previouslyAllowed = _sent.where((id) {
      final m = active[id];
      if (m == null) return false;
      return client
              .userDeviceKeys[m.senderId]
              ?.deviceKeys[m.deviceId]
              ?.encryptToDevice ==
          true;
    }).toSet();
    if (_sent.difference(previouslyAllowed).isNotEmpty) {
      // A departed device must not be able to read subsequent media.
      _index = (_index + 1) % 255;
      _received.retainAll(previouslyAllowed);
      await _rotate();
      check();
    }
    final missing = <String>{
      for (final member in active.values)
        if (client.userDeviceKeys[member.senderId]?.deviceKeys[member
                .deviceId] ==
            null)
          member.senderId!,
    };
    if (missing.isNotEmpty) {
      await client.updateUserDeviceKeys(additionalUsers: missing);
      check();
    }
    final targets = <String, mx.DeviceKeys>{};
    final stillActive = recipients;
    for (final entry in active.entries) {
      if (_sent.contains(entry.key) || !stillActive.containsKey(entry.key)) {
        continue;
      }
      final member = entry.value;
      final device =
          client.userDeviceKeys[member.senderId]?.deviceKeys[member.deviceId];
      if (device == null || !device.encryptToDevice) {
        if (!group) throw CallEndReason.identity;
        continue;
      }
      targets[entry.key] = device;
    }
    if (targets.isNotEmpty) {
      await chat.shareMatrixRtcCallKey(
        key: _key,
        index: _index,
        memberId: own,
        deviceKeys: targets.values.toList(),
      );
      check();
      _sent.addAll(targets.keys);
    }
    for (final id in active.keys) {
      final pending = _pending.remove(id);
      if (pending != null) await _receive(pending);
    }
    _connected();
  });

  Future<void> _receive(mx.ToDeviceEvent event) async {
    if (event.type != CallKeysEventContent.eventType ||
        (!group && event.sender != peer) ||
        service.session.blocks.contains(event.sender) ||
        event.encryptedContent == null ||
        !live) {
      return;
    }
    final CallKeysEventContent content;
    final Uint8List bytes;
    try {
      content = CallKeysEventContent.fromJson(event.content);
      if (content.roomId != room ||
          content.session.application != 'm.call' ||
          content.session.scope != 'm.room' ||
          content.session.callId.isNotEmpty ||
          content.keys.index < 0 ||
          content.keys.index > 255) {
        return;
      }
      bytes = base64Decode(content.keys.key);
      if (bytes.length != 16 && bytes.length != 32) return;
    } catch (_) {
      return;
    }
    final device = content.member.claimedDeviceId;
    final identity = '${event.sender}:$device';
    if (identity == own) return;
    if (!_sent.contains(identity) || !recipients.containsKey(identity)) {
      // To-device events can precede room state within the same /sync.
      if (_pending.length < 128) _pending[identity] = event;
      return;
    }
    final keys = client.userDeviceKeys[event.sender]?.deviceKeys[device];
    if (keys == null ||
        !keys.encryptToDevice ||
        keys.curve25519Key == null ||
        keys.curve25519Key != event.encryptedContent!['sender_key']) {
      return;
    }
    await _provider!.setRawKey(
      bytes,
      participantId: identity,
      keyIndex: content.keys.index,
    );
    _received.add(identity);
    _connected();
  }

  void _connected() {
    if (!live ||
        !_published ||
        _restoring != null ||
        _room?.connectionState != lk.ConnectionState.connected) {
      return;
    }
    final authorised = _sent
        .intersection(_received)
        .intersection(recipients.keys.toSet());
    bool present = false;
    for (final remote in _room!.remoteParticipants.values) {
      final allowed = authorised.contains(remote.identity);
      present |= allowed;
      for (final publication in remote.getTrackPublications()) {
        final wanted =
            allowed &&
            publication.encryptionType == lk.EncryptionType.kGcm &&
            !publication.mimeType.toLowerCase().endsWith('/av1') &&
            (publication.source == lk.TrackSource.microphone ||
                publication.source == lk.TrackSource.camera);
        if (wanted == publication.subscribed ||
            !_subscribing.add(publication.sid)) {
          continue;
        }
        unawaited(
          guarded(() async {
            try {
              if (wanted) {
                await publication.subscribe();
              } else {
                await publication.unsubscribe();
              }
            } finally {
              _subscribing.remove(publication.sid);
            }
          }),
        );
      }
    }
    if ((group || present) && state != CallState.connected) {
      update(CallState.connected);
    } else {
      calls.refresh();
    }
  }

  @override
  bool get cameraEnabled => _room?.localParticipant?.isCameraEnabled() ?? false;
  @override
  bool cameraUnavailable = false;
  @override
  List<CallParticipant> get participants {
    final conference = _room;
    final local = conference?.localParticipant;
    if (conference == null || local == null || !_published) return [];
    final active = recipients;
    CallParticipant tile(lk.Participant p, bool self) {
      final track = p.getTrackPublicationBySource(lk.TrackSource.camera)?.track;
      return (
        identity: p.identity,
        name: self ? own : active[p.identity]!.senderId!,
        local: self,
        speaking: p.isSpeaking,
        muted: self ? microphoneMuted : !p.isMicrophoneEnabled(),
        video: p.isCameraEnabled() && track is lk.VideoTrack ? track : null,
      );
    }

    return [
      tile(local, true),
      for (final p in conference.remoteParticipants.values)
        if (active.containsKey(p.identity) &&
            _sent.contains(p.identity) &&
            _received.contains(p.identity))
          tile(p, false),
    ];
  }

  @override
  Future<void> setCamera(bool enabled) => _camera.synchronized(() async {
    final local = _room?.localParticipant;
    if (!live || local == null || !_published || (enabled && _background)) {
      return;
    }
    cameraUnavailable = false;
    try {
      final publication = await local.setCameraEnabled(enabled);
      if (enabled && publication?.encryptionType != lk.EncryptionType.kGcm) {
        await end(CallEndReason.identity);
        return;
      }
      if (enabled && (!live || _background)) {
        await local.setCameraEnabled(false);
        return;
      }
      if (enabled) video = true;
    } catch (_) {
      cameraUnavailable = true;
      if (!enabled && live) await end(CallEndReason.failed);
    }
    if (live) calls.refresh();
  });

  @override
  Future<void> flipCamera() => _camera.synchronized(() async {
    if (!live || _background || !cameraEnabled) return;
    final track = _room?.localParticipant
        ?.getTrackPublicationBySource(lk.TrackSource.camera)
        ?.track;
    if (track is! lk.LocalVideoTrack) return;
    try {
      await track.setCameraPosition(
        _front ? lk.CameraPosition.back : lk.CameraPosition.front,
      );
      _front = !_front;
      cameraUnavailable = false;
    } catch (_) {
      cameraUnavailable = true;
    }
    if (live) calls.refresh();
  });

  @override
  void background(bool value) {
    _background = value;
    if (value && cameraEnabled) unawaited(setCamera(false));
  }

  @override
  Future<void> answer() async {
    expiry?.cancel();
    await chat.postLoad();
    check();
    if (group) {
      await chat.requestParticipants([mx.Membership.join], true, true);
      check();
    }
    final urls = await client.getLiveKitServiceUrls(check);
    check();
    final existing = members.firstOrNull;
    _sawPeer = existing != null;
    final preferred = existing?.fociPreferred.firstOrNull?.livekitServiceUrl;
    final url = selectFocus(urls, preferred);
    if (incoming && existing == null) throw CallEndReason.elsewhere;
    if (url == null) {
      throw CallEndReason.noFocus;
    }
    await lk.LiveKitClient.initialize();
    check();
    late final lk.LocalAudioTrack track;
    await media.microphone(
      capture: () async {
        track = await lk.LocalAudioTrack.create();
        return track.mediaStream;
      },
    );
    check();
    final options = rtc.KeyProviderOptions(
      sharedKey: false,
      ratchetSalt: Uint8List.fromList('LKFrameEncryptionKey'.codeUnits),
      ratchetWindowSize: 0,
      discardFrameWhenCryptorNotReady: true,
      keyDerivationAlgorithm: rtc.KeyDerivationAlgorithm.kHKDF,
      keyRingSize: 255,
    );
    final native = await rtc.frameCryptorFactory.createDefaultKeyProvider(
      options,
    );
    if (!live) {
      await native.dispose();
      return;
    }
    final provider = _provider = lk.BaseKeyProvider(native, options);
    await _rotate();
    check();
    _subs.add(
      client.onToDeviceEvent.stream.listen(
        (e) => unawaited(guarded(() => _receive(e))),
      ),
    );
    final focus = MatrixRtcFocusPreferred(
      type: 'livekit',
      livekitServiceUrl: url,
      livekitAlias: room,
    );
    final createdAt = DateTime.now();
    late mx.EventId memberEventId;
    Future<void> announce() => _membership.synchronized(() async {
      check();
      _joined = true;
      memberEventId = await chat.setMatrixRtcMembershipState(
        [focus],
        createdAt: createdAt,
        intent: !incoming && video
            ? MatrixRtcCallIntent.video
            : MatrixRtcCallIntent.voice,
      );
    });
    await announce();
    check();
    _refresh = Timer.periodic(
      const Duration(hours: 1),
      (_) => _maintain(announce, renewal: true),
    );
    await _share();
    check();
    _expirySweep = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!live) return;
      if (!group && _sawPeer && members.isEmpty) {
        unawaited(hangUp());
        return;
      }
      if (_renewalPending) {
        _renewalPending = false;
        _maintain(announce, renewal: true);
      }
      _maintain(_share);
    });
    final credentials = await client.liveKitCredentials(url, room, check);
    check();
    final conference = _createRoom(provider);
    _room = conference;
    try {
      await conference.connect(
        credentials.endpoint,
        credentials.jwt,
        connectOptions: lk.ConnectOptions(
          autoSubscribe: false,
          rtcConfiguration: lk.RTCConfiguration(
            iceTransportPolicy: calls.relay
                ? lk.RTCIceTransportPolicy.relay
                : null,
          ),
        ),
      );
    } on lk.ConnectException catch (e) {
      if (e.statusCode == 401 ||
          e.statusCode == 403 ||
          e.reason == lk.ConnectionErrorReason.NotAllowed) {
        throw CallEndReason.authentication;
      }
      throw CallEndReason.network;
    } catch (_) {
      throw calls.relay ? CallEndReason.relayFailed : CallEndReason.network;
    }
    if (!live) {
      await conference.disconnect();
      return;
    }
    if (conference.localParticipant?.identity != own ||
        conference.e2eeManager == null) {
      throw CallEndReason.identity;
    }
    final microphone = await conference.localParticipant!.publishAudioTrack(
      track,
    );
    if (microphone.encryptionType != lk.EncryptionType.kGcm) {
      throw CallEndReason.identity;
    }
    check();
    _published = true;
    if (microphoneMuted) await syncMicrophone();
    check();
    if (!incoming && video) await setCamera(true);
    if (live && !incoming && video && !cameraEnabled) {
      video = false;
      await announce();
    }
    check();
    if (!incoming && existing == null && members.isEmpty) {
      if (!group) update(CallState.ringing);
      notificationId = await chat.sendRtcNotification(
        memberEventId: memberEventId,
        type: group
            ? mx.RtcNotificationType.notification
            : mx.RtcNotificationType.ring,
        mentionRoom: group,
        userIds: group ? null : [peer],
      );
      if (notificationId == null) throw CallEndReason.network;
    }
    _connected();
  }

  lk.Room _createRoom(lk.BaseKeyProvider provider) {
    final conference = lk.Room(
      roomOptions: lk.RoomOptions(
        defaultAudioOutputOptions: const lk.AudioOutputOptions(
          speakerOn: false,
        ),
        encryption: lk.E2EEOptions(keyProvider: provider),
      ),
    );
    conference.events.on<lk.TrackE2EEStateEvent>((event) {
      if (live &&
          (event.state == lk.E2EEState.kEncryptionFailed ||
              event.state == lk.E2EEState.kInternalError)) {
        unawaited(end(CallEndReason.identity));
      }
    });
    // LiveKit distinguishes signalling resume from a complete peer restart.
    // Do not turn an unanswered outgoing call into a connected call.
    void reconnecting() {
      if (!live || !_published) return;
      // Participant events can precede validation of the restored tracks.
      _restoring = Object();
      if (connectedAt != null) update(CallState.reconnecting);
    }

    conference.events.on<lk.RoomResumingEvent>((_) => reconnecting());
    conference.events.on<lk.RoomReconnectingEvent>((_) => reconnecting());
    conference.events.on<lk.RoomReconnectedEvent>((_) {
      if (!live || !_published) return;
      final recovery = _restoring;
      unawaited(
        guarded(() async {
          final local = conference.localParticipant;
          if (local == null ||
              local.identity != own ||
              conference.e2eeManager == null ||
              local
                      .getTrackPublicationBySource(lk.TrackSource.microphone)
                      ?.encryptionType !=
                  lk.EncryptionType.kGcm ||
              local.videoTrackPublications.any(
                (p) => p.encryptionType != lk.EncryptionType.kGcm,
              )) {
            throw CallEndReason.identity;
          }
          await syncMicrophone();
          check();
          if (_background && cameraEnabled) await setCamera(false);
          check();
          if (_restoring != recovery) return;
          _restoring = null;
          _connected();
          _maintain(_share);
        }),
      );
    });
    conference.events.on<lk.RoomDisconnectedEvent>((_) {
      if (live && _published) {
        unawaited(
          end(calls.relay ? CallEndReason.relayFailed : CallEndReason.network),
        );
      }
    });
    conference.events.on<lk.ParticipantDisconnectedEvent>((event) {
      if (live &&
          !group &&
          state == CallState.connected &&
          event.participant.identity.startsWith('$peer:')) {
        update(CallState.reconnecting);
        _connected();
      }
    });
    conference.addListener(_redraw);
    conference.events.on<lk.ParticipantConnectedEvent>((_) => _connected());
    conference.events.on<lk.TrackPublishedEvent>((_) => _connected());
    return conference;
  }

  void _redraw() {
    if (live) calls.refresh();
  }

  @override
  Future<void> selectAudioDevice(String id, {required bool input}) async {
    check();
    final device = lk.MediaDevice(
      id,
      '',
      input ? 'audioinput' : 'audiooutput',
      null,
    );
    if (input) {
      await _room!.setAudioInputDevice(device);
    } else {
      await _room!.setAudioOutputDevice(device);
    }
  }

  @override
  Future<void> mute(bool muted) async {
    final publication = _room?.localParticipant?.getTrackPublicationBySource(
      lk.TrackSource.microphone,
    );
    if (publication != null) {
      if (muted) {
        await publication.mute(stopOnMute: false);
      } else {
        await publication.unmute(stopOnMute: false);
      }
      return;
    }
    await super.mute(muted);
  }

  @override
  Future<void> release(bool signal) async {
    expiry?.cancel();
    _room?.removeListener(_redraw);
    _pending.clear();
    _refresh?.cancel();
    _expirySweep?.cancel();
    for (final sub in _subs) {
      await sub.cancel();
    }

    await Future.wait<void>([
      if (signal &&
          calls.enabled &&
          incoming &&
          !group &&
          reason == CallEndReason.rejected)
        chat
            .sendEvent({
              'm.relates_to': {'rel_type': 'm.reference', 'event_id': id},
            }, type: rtcDecline)
            .timeout(const Duration(seconds: 5)),
      if (_joined)
        _membership
            .synchronized(chat.leaveMatrixRtcCall)
            .timeout(const Duration(seconds: 5)),
      for (final pub in _room?.localParticipant?.videoTrackPublications ?? [])
        if (pub.track != null) pub.track!.stop().then<void>((_) {}),
      media.dispose(published: _published),
      () async {
        try {
          await _room?.disconnect();
        } finally {
          await _room?.dispose();
          await _provider?.keyProvider.dispose();
        }
      }(),
    ]);
  }
}
