// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:collection';

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/contacts.dart' show inviteRoomMembers;
import 'package:resonchat/domain/conversation/room_address.dart';
import 'package:resonchat/protocols/xmpp/connection/reconnect_backoff.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_create.dart';
import 'package:resonchat/protocols/xmpp/muc/room_membership.dart';

/// Joined rooms can have a temporarily unavailable disco response.
typedef RoomJoinResult = ({MUCError? error, RoomInformation? info});

final _log = Logger('RoomLifecycle');

/// Owns the joined-room state and pending requests for one account.
mixin RoomLifecycle {
  XmppConnection? get connection;
  MUCManager? get muc;
  DiscoManager? get disco;
  String? get myJid;
  int get connectionEpoch;
  Future<void> catchUpRoomArchive(String roomJid);

  late final membership = RoomMembership(
    stateFor: groupChatState,
    request: _roomRequest,
    epoch: () => connectionEpoch,
  );

  /// MUC invitations (XEP-0045 mediated and XEP-0249 direct).
  ///
  /// Stable across reconnects. The stanza managers are recreated with each
  /// socket; they only emit [MucInvitationReceivedEvent].
  final _roomInvites = StreamController<MucInvitation>.broadcast();
  Stream<MucInvitation> get roomInvites => _roomInvites.stream;

  final _roomInfoRequests = <String, Future<RoomInformation?>>{};
  final _previewRooms = <String>{};
  bool allowsRoomPreviews(String roomJid) => _previewRooms.contains(roomJid);

  /// Room disco advertises MAM (`urn:xmpp:mam:2`). Keyed by lowercased bare JID.
  final _roomMam = <String, bool>{};

  /// In-flight [joinGroupChat] by lowercased bare room JID (dedupe hub vs UI).
  final _mucJoinsInFlight = <String, Future<RoomJoinResult>>{};

  /// Room disco advertises XEP-0359 (`urn:xmpp:sid:0`). Same key as [_roomMam].
  final _roomStableIds = <String, bool>{};

  late final roomStableIds = UnmodifiableMapView(_roomStableIds);

  void clearRoomPreviews() => _previewRooms.clear();

  void resetRooms() {
    membership.disconnect();
    _previewRooms.clear();
    _roomMam.clear();
    _roomStableIds.clear();
    _roomInfoRequests.clear();
    _mucJoinsInFlight.clear();
  }

  bool handleRoomEvent(XmppEvent event) {
    if (event is MucRoomLeftEvent) {
      _dropRoomState(event.roomJid.toBare().toString());
    } else if (event is MucAffiliationsChangedEvent) {
      final bare = event.roomJid.toBare().toString();
      membership.affiliationsChanged(bare);
    } else if (event is RoomSubjectChangedEvent ||
        event is MemberJoinedEvent ||
        event is MemberChangedEvent ||
        event is MemberLeftEvent ||
        event is MemberChangedNickEvent ||
        event is OwnDataChangedEvent) {
      unawaited(membership.publishRoomState(event));
    } else if (event is MucInvitationReceivedEvent) {
      _roomInvites.add(event.invitation);
    } else {
      return false;
    }
    return true;
  }

  /// Disco#info features for a room (Conversations fetch after join).
  ///
  /// Used to decide [isPrivateAndNonAnonymous] — only then may OMEMO run.
  /// Also caches `muc#roominfo_changesubject` / `muc#roomconfig_changesubject`
  /// for [RoomMembership.selfCapabilities].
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
    final key = roomCacheKey(bare);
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
    final key = roomCacheKey(roomJid);
    final epoch = connectionEpoch;
    final state = await groupChatState(roomJid);
    if (epoch != connectionEpoch) return null;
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

  /// Conversations `MultiUserChatManager.setSubject`.
  Future<void> setGroupChatSubject(String roomJid, String subject) async {
    final manager = muc;
    if (manager == null) return;
    await manager.setSubject(JID.fromString(roomJid).toBare(), subject);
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
    if (_mucJoinsInFlight.containsKey(roomCacheKey(roomJid)) ||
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
    unawaited(membership.refresh(roomJid, force: false));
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
    _roomInfoRequests.remove(roomCacheKey(bare));
    return true;
  }

  /// Cancel an in-progress room configuration session.
  Future<void> cancelRoomConfigForm(String roomJid) async {
    final connection = this.connection;
    if (connection == null) return;
    final bare = JID.fromString(roomJid).toBare().toString();
    try {
      await connection.sendStanza(mucRequest(bare, mucOwnerCancelQuery()));
    } catch (e) {
      _log.warning('cancelRoomConfigForm $bare: $e');
    }
  }

  /// Conversations `MultiUserChatManager.invite` (mediated invite).
  Future<bool> inviteToRoom(String roomJid, String inviteeBareJid) async {
    final connection = this.connection;
    if (connection == null) return false;
    final bare = JID.fromString(roomJid).toBare().toString();
    final invitee = JID.fromString(inviteeBareJid).toBare();
    if (!await membership.prepareInvite(bare, invitee)) return false;
    final manager = muc;
    if (manager == null) return false;
    try {
      await manager.invite(JID.fromString(bare), invitee);
      return true;
    } catch (e) {
      _log.warning('invite to $bare failed: $e');
      return false;
    }
  }

  void _cacheRoomPolicy(String bare, RoomInformation info) {
    final key = bare.toLowerCase();
    _roomMam[key] = info.features.contains(mamXmlns);
    _roomStableIds[key] = info.features.contains(stableIdXmlns);
    membership.updatePolicy(bare, info);
    if (isUnlistedPrivateGroup(info.features)) {
      _previewRooms.add(bare);
    } else {
      _previewRooms.remove(bare);
    }
  }

  /// Affiliation roster for OMEMO (Conversations `MucOptions.getMembers`).
  ///
  /// The picker can open as soon as disco completes. A send must still wait
  /// for the affiliation list, which includes offline members.
  Future<List<Occupant>> roomCryptoMembers(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final epoch = connectionEpoch;
    final key = roomCacheKey(bare);
    final join = _mucJoinsInFlight[key];
    if (join != null && (await join).error != null) return const [];
    final state = await groupChatState(bare);
    if (epoch != connectionEpoch || state?.joined != true) return const [];
    // A profile refresh may already be learning that the room became public.
    if (_roomInfoRequests.containsKey(key)) {
      await queryRoomInformation(bare);
    }
    if (epoch != connectionEpoch || state == null) return const [];
    return membership.cryptoMembers(bare, state);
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
          membership.resetRoom(bare);
        }
        // A locked room has no usable policy until the owner submits the form.
        if (creating) return (error: null, info: null);
        // Some rooms disclose their policy only to occupants. Reuse this
        // post-join response for both MAM and encryption eligibility.
        final info = await queryRoomInformation(bare);
        if (cancelled()) return (error: RoomNotJoinedError(), info: null);
        // Login may rejoin without changing the stored nick. No chat or
        // profile needs to be open for membership to become current.
        unawaited(membership.refresh(bare, force: false));
        if (joining && (_roomMam[key] ?? false)) {
          unawaited(catchUpRoomArchive(bare));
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
    // (maxstanzas=0): MAM rooms catch up via [catchUpRoomArchive]; omitting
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
    final key = roomCacheKey(bare);
    _mucJoinsInFlight.remove(key);
    _roomInfoRequests.remove(key);
    _roomMam.remove(key);
    _roomStableIds.remove(key);
    _previewRooms.remove(bare);
    membership.leave(bare);
  }

  /// The current state of [roomJid], or null when we are not in it.
  Future<RoomState?> groupChatState(String roomJid) async =>
      await muc?.getRoomState(JID.fromString(roomJid));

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
}
