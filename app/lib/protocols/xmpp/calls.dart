// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:moxxmpp/moxxmpp.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/domain/account/account.dart' as status;
import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/webrtc/media.dart';
import 'package:resonchat/protocols/xmpp/connection/ice_recovery.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

bool winsProposal(
  String localId,
  String localJid,
  String remoteId,
  String remoteJid,
) => localId == remoteId
    ? localJid.compareTo(remoteJid) <= 0
    : localId.compareTo(remoteId) < 0;

CallEndReason _remoteReason(XMLNode node) => jingleEndReason(
  node
      .firstTag('reason')
      ?.children
      .where((child) => child.tag != 'text')
      .firstOrNull
      ?.tag,
);

CallEndReason jingleEndReason(String? reason) => switch (reason) {
  'busy' => CallEndReason.busy,
  'decline' => CallEndReason.rejected,
  'timeout' || 'expired' => CallEndReason.timeout,
  'connectivity-error' || 'failed-transport' => CallEndReason.network,
  'security-error' => CallEndReason.identity,
  'success' || 'cancel' || 'gone' || null => CallEndReason.normal,
  _ => CallEndReason.failed,
};

String jingleTermination(CallEndReason? reason, {required bool connected}) =>
    switch (reason) {
      CallEndReason.rejected => 'decline',
      CallEndReason.busy => 'busy',
      CallEndReason.timeout => 'timeout',
      CallEndReason.network ||
      CallEndReason.relayFailed ||
      CallEndReason.noRelay => 'connectivity-error',
      CallEndReason.identity => 'security-error',
      CallEndReason.normal ||
      CallEndReason.elsewhere => connected ? 'success' : 'cancel',
      _ => 'failed-application',
    };

/// Returns the media proposed by a JMI proposal or Jingle session-initiate.
///
/// Only direct audio and optional video sessions are accepted. Unknown media,
/// duplicate content names or a video-only offer are rejected before the call
/// is claimed or the user is rung.
Set<String>? jingleMediaSet(XMLNode node) {
  final jingle = node.tag == 'jingle';
  final descriptions = <String>[];
  if (jingle) {
    final contents = node.findTags('content');
    if (contents.isEmpty) return null;
    final names = <String>{};
    for (final content in contents) {
      final name = content.attributes['name'];
      if (name is! String || name.isEmpty || !names.add(name)) return null;
      final list = content.findTags('description', xmlns: rtpNs);
      if (list.length != 1) return null;
      final media = list.single.attributes['media'];
      if (media is! String) return null;
      descriptions.add(media);
    }
  } else {
    final list = node.findTags('description', xmlns: rtpNs);
    if (list.isEmpty) return null;
    for (final desc in list) {
      final media = desc.attributes['media'];
      if (media is! String) return null;
      descriptions.add(media);
    }
  }
  final result = <String>{};
  for (final media in descriptions) {
    if (media != 'audio' && media != 'video') return null;
    if (!result.add(media)) return null;
  }
  // Every session carries the microphone stream; video is additive.
  if (!result.contains('audio')) return null;
  return result;
}

/// Handles voice and video invitations and Jingle signaling for XMPP direct
/// chats.
class XmppCalls extends AccountCalls {
  XmppCalls(this.session) : super(session.account) {
    session.xmpp.callsEnabled = () => calls.enabled && !disposed;
    session.xmpp.onJingle = _receive;
    calls.policy.addListener(_refresh);
  }
  final XmppSession session;
  @override
  bool get supportsVideo => true;
  bool get active {
    final current = calls.current;
    return current is _XmppCall && current.live && current.service == this;
  }

  void blocksChanged() {
    final current = calls.current;
    if (active &&
        current != null &&
        session.xmpp.blockedJids.contains(current.peer)) {
      unawaited(current.hangUp());
    }
    availabilityChanged();
  }

  final _seen = <String>{};
  void _refresh() =>
      unawaited(session.xmpp.refreshCallFeatures().catchError((Object _) {}));

  @override
  bool canCall(String conversationId) =>
      calls.enabled && canCallWhenEnabled(conversationId);

  @override
  bool canCallWhenEnabled(String conversationId) =>
      !disposed &&
      conversationId.contains('@') &&
      !conversationId.contains('/') &&
      session.status == status.ConnectionStatus.connected &&
      session.xmpp.jingle != null &&
      conversationId != session.xmpp.myJid &&
      !session.xmpp.blockedJids.contains(conversationId);

  @override
  Future<CallSession> startCall(
    String conversationId, {
    bool video = false,
  }) async {
    if (!canCall(conversationId)) throw StateError('Unavailable');
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    var videoCall = video;
    final call = _XmppCall(this, conversationId, id, false)..video = videoCall;
    if (!claim(call)) throw StateError('Busy');
    await call.guarded(() async {
      final xmpp = session.xmpp;
      final disco = xmpp.disco;
      final resources = xmpp.presence
          .resources(conversationId)
          .take(8)
          .toList();
      if (disco != null && resources.isNotEmpty) {
        final features = await Future.wait(
          resources.map((full) async {
            try {
              final info = await disco
                  .discoInfoQuery(JID.fromString(full))
                  .timeout(const Duration(seconds: 3));
              if (info.isType<DiscoInfo>()) {
                return info.get<DiscoInfo>().features.toSet();
              }
            } catch (_) {}
            return <String>{};
          }),
        );
        call.check();
        final audio = {jingleNs, iceNs, dtlsNs, rtpAudioNs};
        var index = videoCall
            ? features.indexWhere(
                (set) => set.containsAll({...audio, rtpVideoNs}),
              )
            : features.indexWhere((set) => set.containsAll(audio));
        if (index < 0 && videoCall) {
          // A contact may only advertise audio on its current resource.
          final audioIndex = features.indexWhere(
            (set) => set.containsAll(audio),
          );
          if (audioIndex >= 0) {
            videoCall = false;
            call.video = false;
            index = audioIndex;
          }
        }
        if (index >= 0 &&
            features.every((set) => set.isNotEmpty && !set.contains(jmiNs))) {
          call.target = resources[index];
          call.update(CallState.connecting);
          await call.initiate();
          return;
        }
      }
      await call.jingle.message(
        conversationId,
        id,
        'propose',
        media: call.video ? const ['audio', 'video'] : const ['audio'],
      );
    });
    return call;
  }

  Future<bool> _receive(String from, XMLNode node) async {
    if (!calls.enabled || disposed) return false;
    final iq = node.tag == 'jingle';
    final id = node.attributes[iq ? 'sid' : 'id'];
    final action = iq ? node.attributes['action'] : node.tag;
    if (id is! String || id.isEmpty || id.length > 256 || action is! String) {
      return false;
    }
    final bare = from.split('/').first;
    final current = calls.current;
    if (!iq &&
        bare == session.xmpp.myJid &&
        current is _XmppCall &&
        current.service == this &&
        current.id == id &&
        current.state == CallState.incoming &&
        ['proceed', 'reject', 'accept'].contains(action)) {
      unawaited(current.end(CallEndReason.elsewhere, signal: false));
      return true;
    }
    if (!canCall(bare) || (iq && !from.contains('/'))) return false;
    final initiate = iq && action == 'session-initiate';
    if (initiate || (!iq && action == 'propose')) {
      if (node.firstTag('muji') != null) return false;
      final media = jingleMediaSet(node);
      if (media == null) return false;
      final video = media.contains('video');
      if (initiate &&
          current is _XmppCall &&
          current.service == this &&
          current.id == id &&
          current.incoming &&
          current.target == from &&
          current.state == CallState.connecting &&
          current.offer == null &&
          current.video == video) {
        current.offer = node;
        unawaited(current.guarded(current.respond));
        return true;
      }
      final generation = calls.generation;
      final connection = session.xmpp.jingle;
      try {
        final chat = await session.db.getChat(bare);
        if (chat?.isGroup == true ||
            chat?.muted == true ||
            (!await session.db.knownPeer(bare) &&
                !await appPrefs.strangerCalls())) {
          return false;
        }
      } catch (_) {
        return false;
      }
      if (generation != calls.generation ||
          !canCall(bare) ||
          session.xmpp.jingle != connection) {
        return false;
      }
      if (!_seen.add('$bare/$id')) return false;
      if (_seen.length > 256) _seen.remove(_seen.first);
      if (!iq &&
          current is _XmppCall &&
          current.live &&
          current.service == this &&
          !current.incoming &&
          current.peer == bare &&
          current.target == null) {
        if (winsProposal(current.id, session.xmpp.myJid!, id, bare)) {
          return true;
        }
        await current.end(CallEndReason.elsewhere);
        if (generation != calls.generation || !canCall(bare)) return false;
      }
      final call = _XmppCall(this, bare, id, true)
        ..video = video
        ..target = from;
      if (!claim(call)) {
        if (!iq) {
          unawaited(
            call.jingle.message(from, id, 'reject').catchError((Object _) {}),
          );
        }
        return false;
      }
      if (iq) {
        call.offer = node;
        unawaited(
          call.guarded(() => call.send('session-info', [jingleRinging()])),
        );
      } else {
        unawaited(call.guarded(() => call.jingle.message(from, id, 'ringing')));
      }
      return true;
    }
    if (current is! _XmppCall ||
        current.service != this ||
        current.peer != bare ||
        current.id != id ||
        !current.live ||
        (iq && from != current.target)) {
      return false;
    }
    if (!iq) {
      if (action == 'finish' && current.target == from) {
        unawaited(current.end(_remoteReason(node), signal: false));
      } else if (action == 'proceed' &&
          !current.incoming &&
          current.target == null &&
          from.contains('/')) {
        final device = node.firstTag('device', xmlns: omemoDtlsNs);
        if (device != null) {
          current.device = int.tryParse('${device.attributes["id"]}');
          if (current.device == null) return false;
        }
        current.target = from;
        current.update(CallState.connecting);
        unawaited(current.guarded(current.initiate));
      } else if (action == 'ringing' &&
          !current.incoming &&
          current.target == null) {
        current.update(CallState.ringing);
      } else if ((action == 'reject' &&
              !current.incoming &&
              (current.target == null ||
                  (current.target == from && !current._ready))) ||
          (action == 'retract' &&
              current.incoming &&
              current.offer == null &&
              current.target == from)) {
        unawaited(
          current.end(
            action == 'reject' ? CallEndReason.rejected : CallEndReason.normal,
            signal: false,
          ),
        );
      }
      return true;
    }
    switch (action) {
      case 'session-accept':
        if (current.incoming ||
            current.pc == null ||
            current._ready ||
            (current.state != CallState.connecting &&
                current.state != CallState.ringing)) {
          return false;
        }
        current.update(CallState.connecting);
        unawaited(current.guarded(() => current.remote(node, 'answer')));
      case 'transport-info':
        unawaited(
          current.guarded(
            () => current._negotiation.synchronized(
              () => current.candidates(node),
            ),
          ),
        );
      case 'session-terminate':
        unawaited(current.end(_remoteReason(node), signal: false));
      case 'session-info':
        if (!current.incoming &&
            !current._ready &&
            current.state == CallState.connecting &&
            node.firstTag('ringing', xmlns: rtpInfoNs) != null) {
          current.update(CallState.ringing);
        }
        break;
      default:
        return false;
    }
    return true;
  }

  @override
  Future<void> dispose() async {
    calls.policy.removeListener(_refresh);
    session.xmpp.onJingle = null;
    await super.dispose();
    session.xmpp.callsEnabled = null;
  }
}

class _XmppCall extends WebRtcCall implements VideoCallStreams {
  _XmppCall(this.service, String peer, String id, bool incoming)
    : super(service.account, peer, peer, id, incoming);
  final XmppCalls service;
  // Each XMPP connection installs its own managers.
  JingleManager get jingle =>
      service.session.xmpp.jingle ?? (throw CallEndReason.network);
  String? target;
  XMLNode? offer;
  rtc.RTCPeerConnection? pc;
  final _local = <({String? mid, String line})>[];
  final _remote = <rtc.RTCIceCandidate>[];
  bool _ready = false;
  var _contents = <XMLNode>[];
  int? device;
  @override
  rtc.MediaStream? get localVideoStream => media.localVideoStream;
  @override
  rtc.MediaStream? get remoteVideoStream => media.remoteVideoStream;
  @override
  bool get hasLocalVideo => media.hasLocalVideo;
  @override
  bool get hasRemoteVideo => media.hasRemoteVideo;
  @override
  int? get boundOmemoDevice => connectedAt == null ? null : device;

  @override
  CallEndReason get deadlineReason {
    if (pc != null && state == CallState.connecting && _ready) {
      return _networkFailure;
    }
    return super.deadlineReason;
  }

  final _negotiation = Lock();
  String? _remoteSdp;
  String? _remoteSetup;
  final _retired = <String>{};
  bool _restarting = false;

  bool _relayCandidate = false;
  bool _turnAvailable = false;
  CallEndReason? _discoveryFailure;
  Future<List<Map<String, dynamic>>> _servers() async {
    _discoveryFailure = null;
    final servers = await jingle.iceServers(
      onFailure: (failure) {
        _discoveryFailure = switch (failure) {
          IceDiscoveryFailure.authentication => CallEndReason.authentication,
          IceDiscoveryFailure.unsupported => CallEndReason.noRelay,
          IceDiscoveryFailure.unavailable => CallEndReason.network,
        };
      },
    );
    check();
    if (calls.relay && !_turnAvailable && _discoveryFailure != null) {
      throw _discoveryFailure!;
    }
    return servers;
  }

  CallEndReason get _networkFailure => !_turnAvailable
      ? _discoveryFailure ?? CallEndReason.noRelay
      : !_relayCandidate
      ? CallEndReason.relayFailed
      : CallEndReason.network;
  String? _ignoredOffer;
  late final _recovery = IceRecovery(
    this,
    online: () =>
        service.session.status == status.ConnectionStatus.connected &&
        service.session.xmpp.jingle != null,
    restart: (current) => _negotiation.synchronized(() => _restart(current)),
  );

  Future<void> _restart(bool Function() current) async {
    if (!current()) return;
    // Replace an unanswered offer only after the first attempt had a chance
    // to receive trickled candidates. Never roll back a completed exchange.
    if (_restarting) {
      await pc!.setLocalDescription(rtc.RTCSessionDescription('', 'rollback'));
      _restarting = false;
      if (!current()) return;
    }
    final servers = await _servers();
    if (!current()) return;
    if (hasTurnServer(servers)) {
      _turnAvailable = true;
      await pc!.setConfiguration({
        'iceServers': servers,
        'sdpSemantics': 'unified-plan',
        if (calls.relay) 'iceTransportPolicy': 'relay',
      });
      if (!current()) return;
    }
    final offer = await pc!.createOffer({'iceRestart': true});
    if (!current()) return;
    _restarting = true;
    await _restartDescription(offer, true);
  }

  Future<void> _restartDescription(
    rtc.RTCSessionDescription sdp,
    bool offer,
  ) async {
    check();
    _contents = [];
    _relayCandidate = false;
    _local.clear();
    await pc!.setLocalDescription(sdp);
    check();
    final nodes = JingleSdp.encode(sdp.sdp!);
    final contents = nodes.where((node) => node.tag == 'content').toList();
    if (contents.isEmpty) throw const FormatException('Missing content');
    if (!offer) _ignoredOffer = null;
    // Conversations treats a candidate-free transport-info as a restart offer.
    // The answer travels with the first trickled candidate.
    if (offer) {
      await send('transport-info', [
        for (final content in contents) jingleTransportInfo(content),
      ]);
    }
    _contents = contents;
    for (final content in contents) {
      final name = content.attributes['name'] as String;
      final transport = content.firstTag('transport')!;
      for (final c in transport.findTags('candidate')) {
        _local.add((mid: name, line: JingleSdp.candidateLine(c)));
      }
    }
    final queued = List.of(_local);
    _local.clear();
    for (final item in queued) {
      unawaited(guarded(() => _trickle(item.mid, item.line)));
    }
  }

  Future<void> send(String action, List<XMLNode> children) async {
    check();
    if (action == 'transport-info') {
      // A missed IQ acknowledgement is not a media failure. Other candidates
      // can still connect, or a pending restart can complete via its answer.
      final manager = service.session.xmpp.jingle;
      if (manager == null) return;
      try {
        await manager.send(target!, id, action, children);
      } on TimeoutException {
        return;
      } on StateError {
        // An individual candidate may refer to a superseded ICE generation.
        return;
      }
      return;
    }
    await jingle.send(target!, id, action, children);
  }

  @override
  Future<void> answer() async {
    if (offer != null) return respond();
    final om = service.session.xmpp.omemo;
    final own = await om?.getDeviceId();
    check();
    // Stop ringing on our other resources and address only the proposing device.
    final bare = service.session.xmpp.myJid;
    if (bare != null) {
      unawaited(jingle.message(bare, id, 'accept').catchError((Object _) {}));
    }
    await jingle.message(target!, id, 'proceed', device: own);
  }

  Future<void> _prepare() async {
    final servers = await _servers();
    check();
    _turnAvailable = hasTurnServer(servers);
    final connection = pc = await media.connect({
      'iceServers': servers,
      'sdpSemantics': 'unified-plan',
    });
    connection.onIceCandidate = (c) {
      final line = c.candidate;
      if (!live || line == null || line.isEmpty) return;
      if (line.contains(' typ relay')) _relayCandidate = true;
      if (_contents.isEmpty) {
        _local.add((mid: c.sdpMid, line: line));
      } else {
        unawaited(guarded(() => _trickle(c.sdpMid, line)));
      }
    };
    connection.onIceGatheringState = (value) {
      if (live &&
          connectedAt == null &&
          calls.relay &&
          !_relayCandidate &&
          value == rtc.RTCIceGatheringState.RTCIceGatheringStateComplete) {
        unawaited(end(CallEndReason.relayFailed));
      }
    };
    connection.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        unawaited(guarded(() => media.play(event.streams.first)));
      }
    };
    connection.onIceConnectionState = (value) {
      if (!live || connectedAt == null) return;
      switch (value) {
        case rtc.RTCIceConnectionState.RTCIceConnectionStateFailed:
        case rtc.RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          _recovery.disconnected();
        case rtc.RTCIceConnectionState.RTCIceConnectionStateConnected:
        case rtc.RTCIceConnectionState.RTCIceConnectionStateCompleted:
          if (state == CallState.reconnecting &&
              connection.connectionState ==
                  rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
            _recovery.connected();
          }
        default:
          break;
      }
    };
    connection.onConnectionState = (value) {
      if (!live) return;
      switch (value) {
        case rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _recovery.connected();
        case rtc.RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          _recovery.disconnected();
        case rtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          if (connectedAt == null) {
            unawaited(end(_networkFailure));
          } else {
            _recovery.disconnected();
          }
        default:
          break;
      }
    };
    final stream = await media.microphone(video: video);
    check();
    for (final track in stream.getTracks()) {
      await connection.addTrack(track, stream);
    }
    check();
  }

  Future<void> initiate() async {
    await _prepare();
    await _describe(await pc!.createOffer(), 'session-initiate');
  }

  Future<void> respond() async {
    await _prepare();
    await remote(offer!, 'offer');
    await _describe(await pc!.createAnswer(), 'session-accept');
  }

  Future<void> _describe(rtc.RTCSessionDescription sdp, String action) async {
    check();
    await pc!.setLocalDescription(sdp);
    final nodes = JingleSdp.encode(sdp.sdp!);
    final contents = nodes.where((node) => node.tag == 'content').toList();
    if (contents.isEmpty) throw const FormatException('Missing content');
    if (action == 'session-accept') {
      final localSetup = contents.first
          .firstTag('transport')!
          .firstTag('fingerprint')!
          .attributes['setup'];
      _remoteSetup = localSetup == 'active' ? 'passive' : 'active';
    }
    if (device != null) {
      for (final content in contents) {
        final fp = content.firstTag('transport')!.firstTag('fingerprint')!;
        try {
          final encrypted = await service.session.xmpp.moxxOmemo!
              .sealFingerprint(peer, device!, fp.innerText());
          fp.attributes['xmlns'] = omemoDtlsNs;
          fp.children = [encrypted];
          fp.text = null;
        } catch (_) {
          throw CallEndReason.identity;
        }
        check();
      }
    }
    await send(action, nodes);
    _contents = contents;
    final queued = List.of(_local);
    _local.clear();
    for (final item in queued) {
      unawaited(guarded(() => _trickle(item.mid, item.line)));
    }
  }

  XMLNode _contentFor(String? mid) {
    if (_contents.isEmpty) throw StateError('Missing content');
    if (mid == null) return _contents.first;
    return _contents.firstWhere(
      (content) => content.attributes['name'] == mid,
      orElse: () => _contents.first,
    );
  }

  Future<void> _trickle(String? mid, String line) async {
    await send('transport-info', [
      jingleTransportInfo(
        _contentFor(mid),
        candidates: [JingleSdp.candidate(line)],
      ),
    ]);
  }

  Future<void> remote(XMLNode node, String type) async {
    final contents = node.findTags('content');
    if (contents.isEmpty) throw const FormatException('Missing content');
    var firstFp = contents.first
        .firstTag('transport', xmlns: iceNs)!
        .findTags('fingerprint')
        .single;
    for (final content in contents) {
      final fp = content
          .firstTag('transport', xmlns: iceNs)!
          .findTags('fingerprint')
          .single;
      if (fp.attributes['xmlns'] == omemoDtlsNs) {
        try {
          final encrypted = fp.findTags('encrypted').single;
          if (encrypted.attributes['xmlns'] !=
              'eu.siacs.conversations.axolotl') {
            throw CallEndReason.identity;
          }
          final result = await service.session.xmpp.moxxOmemo!.openFingerprint(
            peer,
            encrypted,
          );
          if (device != null && result.device != device) {
            throw CallEndReason.identity;
          }
          device = result.device;
          fp.attributes['xmlns'] = dtlsNs;
          fp.children = [];
          fp.text = result.value;
          check();
        } catch (_) {
          throw CallEndReason.identity;
        }
      } else if (device != null) {
        throw CallEndReason.identity;
      }
    }
    firstFp = contents.first
        .firstTag('transport', xmlns: iceNs)!
        .findTags('fingerprint')
        .single;
    final sdp = JingleSdp.decode(node);
    await pc!.setRemoteDescription(rtc.RTCSessionDescription(sdp, type));
    _remoteSdp = sdp;
    _remoteSetup = firstFp.attributes['setup'] as String;
    check();
    _ready = true;
    for (final c in _remote) {
      await pc!.addCandidate(c);
    }
    _remote.clear();
  }

  Future<void> candidates(XMLNode node) async {
    final contents = node.findTags('content');
    if (contents.isEmpty) return;
    final previous = _remoteSdp;
    final first = contents.first;
    final transport = first.firstTag('transport', xmlns: iceNs)!;
    final user = transport.attributes['ufrag'];
    if (previous != null &&
        user is String &&
        transport.attributes['pwd'] is String) {
      var restart = false;
      for (final content in contents) {
        final name = content.attributes['name'];
        final t = content.firstTag('transport', xmlns: iceNs);
        final u = t?.attributes['ufrag'];
        if (name is! String || u is! String) continue;
        if (!previous.contains('a=mid:$name\r\na=sendrecv') &&
            !previous.contains('a=mid:$name\r\n')) {
          return;
        }
        final section = _sectionForMid(previous, name);
        if (section != null &&
            !section.any((line) => line == 'a=ice-ufrag:$u')) {
          restart = true;
        }
      }
      if (restart) {
        if (_retired.contains(user)) return;
        final local = _contents.firstOrNull
            ?.firstTag('transport')
            ?.firstTag('fingerprint')
            ?.attributes['setup'];
        final setup = _remoteSetup == 'actpass'
            ? (local == 'active' ? 'passive' : 'active')
            : _remoteSetup!;
        if (user == _ignoredOffer) return;
        final noCandidates = contents.every(
          (content) =>
              content.firstTag('transport')?.findTags('candidate').isEmpty ??
              true,
        );
        final collision = _restarting && noCandidates;
        if (collision) {
          // The Jingle initiator wins glare. Ignore subsequent trickle for the
          // losing offer; the responder rolls back before applying our offer.
          if (!incoming) {
            _ignoredOffer = user;
            return;
          }
          await pc!.setLocalDescription(
            rtc.RTCSessionDescription('', 'rollback'),
          );
          check();
          _restarting = false;
        }
        final answer = _restarting;
        _recovery.negotiated();
        final sdp = JingleSdp.restartAll(
          previous,
          contents,
          setup: answer ? setup : 'actpass',
        );
        await pc!.setRemoteDescription(
          rtc.RTCSessionDescription(sdp, answer ? 'answer' : 'offer'),
        );
        check();
        _retired.addAll(
          RegExp(r'a=ice-ufrag:([^\r\n]+)')
              .allMatches(previous)
              .map((m) => m.group(1)!),
        );
        _remoteSdp = sdp;
        _remoteSetup = setup;
        _restarting = false;
        if (!answer) await _restartDescription(await pc!.createAnswer(), false);
      }
    }
    for (final content in contents) {
      final name = content.attributes['name'];
      if (name is! String) continue;
      final t = content.firstTag('transport', xmlns: iceNs);
      if (t == null) continue;
      final index = _mediaIndex(_remoteSdp ?? '', name);
      for (final c in t.findTags('candidate')) {
        final candidate = rtc.RTCIceCandidate(
          JingleSdp.candidateLine(c),
          name,
          index,
        );
        if (!_ready) {
          if (_remote.length < 128) _remote.add(candidate);
        } else {
          check();
          await pc!.addCandidate(candidate);
        }
      }
    }
  }

  static List<String>? _sectionForMid(String sdp, String mid) {
    final lines = sdp.split('\r\n');
    var start = -1;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].startsWith('m=')) start = i;
      if (start >= 0 && lines[i] == 'a=mid:$mid') {
        final section = <String>[];
        for (var j = start; j < lines.length; j++) {
          if (j > start && lines[j].startsWith('m=')) break;
          section.add(lines[j]);
        }
        return section;
      }
    }
    return null;
  }

  static int _mediaIndex(String sdp, String mid) {
    var index = -1;
    for (final line in sdp.split('\r\n')) {
      if (line.startsWith('m=')) {
        index++;
      } else if (line == 'a=mid:$mid') {
        return index < 0 ? 0 : index;
      }
    }
    return 0;
  }

  @override
  Future<void> release(bool signal) async {
    _recovery.cancel();
    if (signal && calls.enabled && service.session.xmpp.jingle != null) {
      final task = target != null && (offer != null || !incoming)
          ? jingle.send(target!, id, 'session-terminate', [
              jingleReason(
                jingleTermination(reason, connected: connectedAt != null),
              ),
            ])
          : jingle.message(
              incoming ? target! : peer,
              id,
              incoming ? 'reject' : 'retract',
            );
      unawaited(task.catchError((Object _) {}));
    }
    await Future.wait([
      if (pc != null) pc!.close().whenComplete(pc!.dispose),
      media.dispose(),
    ]);
  }
}
