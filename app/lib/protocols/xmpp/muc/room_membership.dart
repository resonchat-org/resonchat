// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:collection/collection.dart' show ListEquality;
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';
import 'package:resonchat/protocols/xmpp/muc/muc_iq.dart';

final _log = Logger('RoomMembership');

typedef _AffiliationRoster = ({List<Occupant> members, bool complete});

typedef _RoomPolicy = ({
  bool membersOnly,
  bool privateNonAnonymous,
  bool nonAnonymous,
  bool moderation,
  bool occupantIds,
  bool changeSubject,
  bool allowInvites,
  String? allowPm,
});

/// Per-account MUC privileges, live affiliations and saved display rosters.
class RoomMembership {
  RoomMembership({
    required this._stateFor,
    required this._request,
    required this._epoch,
  });

  final Future<RoomState?> Function(String) _stateFor;
  final Future<XMLNode?> Function(StanzaDetails) _request;
  final int Function() _epoch;
  final _policies = <String, _RoomPolicy>{};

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

  /// Last non-empty display roster per lowercased bare room JID.
  final _savedMembers = <String, List<Occupant>>{};
  final _unsavedRosters = <String>{};

  /// Writes that roster. Set by the account hub; the connection has no database.
  Future<void> Function(GroupChat room)? onRoster;

  bool isMembersOnly(String roomJid) =>
      _policies[JID.fromString(roomJid).toBare().toString()]?.membersOnly ??
      false;

  bool isPrivateNonAnonymous(String? bare) =>
      _policies[bare]?.privateNonAnonymous ?? false;

  /// The read ring may use a saved display roster, but a permanent displayed
  /// status requires every current member, including offline affiliates.
  Set<String>? readAudience(String bare, RoomState state, String own) {
    final roster = _affiliations[bare];
    if (state.roomJid.toBare().toString() != bare ||
        !state.joined ||
        !isPrivateNonAnonymous(bare) ||
        roster == null ||
        !roster.complete ||
        _affiliationRequests.containsKey(bare)) {
      return null;
    }
    final audience = <String>{};
    for (final member in roster.members.followedBy(
      state.members.values.map(Occupant.from),
    )) {
      if (!member.isMemberOrAbove) continue;
      final jid = member.realJid?.toLowerCase();
      if (jid == null || !jid.contains('@')) return null;
      if (jid != own.toLowerCase()) audience.add(jid);
    }
    return audience.isEmpty ? null : audience;
  }

  void updatePolicy(String bare, RoomInformation info) {
    final encryptable = isPrivateAndNonAnonymous(info.features);
    final previous = _policies[bare];
    if (previous != null && previous.privateNonAnonymous != encryptable) {
      _clearRoomAffiliations(bare);
    }
    final form = info.roomInfo;
    String? value(String name) =>
        (form?.getFieldByVar('muc#roomconfig_$name') ??
                form?.getFieldByVar('muc#roominfo_$name'))
            ?.values
            .firstOrNull;
    _policies[bare] = (
      membersOnly: info.features.contains('muc_membersonly'),
      privateNonAnonymous: encryptable,
      nonAnonymous: isNonAnonymousRoom(info.features),
      moderation: info.features.contains(messageModerateXmlns),
      occupantIds: info.features.contains(occupantIdXmlns),
      changeSubject: value('changesubject') == '1',
      allowInvites: const {'1', 'true'}.contains(value('allowinvites')),
      allowPm: form
          ?.getFieldByVar('muc#roomconfig_allowpm')
          ?.values
          .firstOrNull,
    );
  }

  void resetRoom(String bare) {
    _policies.remove(bare);
    _clearRoomAffiliations(bare);
  }

  /// Bind at the message's delivery time, not when the user later replies.
  /// Only trust XEP-0421 from a room advertising support. MAM, delayed and
  /// mirrored messages must never borrow today's occupant for yesterday's nick.
  String privateIdentity(
    String bare,
    RoomMember? member, {
    String? occupantId,
  }) {
    if (_policies[bare]?.occupantIds == true) {
      if (member?.occupantId != null &&
          occupantId != null &&
          member!.occupantId != occupantId) {
        return '';
      }
      final id = occupantId ?? member?.occupantId;
      if (id != null && id.isNotEmpty) return 'id:$id';
    }
    final jid = member?.realJid?.toBare();
    return jid == null || jid.domain.isEmpty ? '' : 'jid:$jid';
  }

  /// Never use the saved display roster to authorize a delivery.
  Future<RoomRecipient?> privateRecipient(String bare, String nick) async {
    if (nick.trim().isEmpty) return null;
    final epoch = _epoch();
    final state = await _stateFor(bare);
    if (epoch != _epoch() ||
        state == null ||
        !state.joined ||
        state.roomJid.toBare().toString() != bare ||
        state.nick == nick ||
        !_roomCapabilities(bare, state).allowPm) {
      return null;
    }
    final member = state.members[nick];
    if (member == null ||
        member.nick != nick ||
        member.role == Role.none ||
        member.affiliation == Affiliation.outcast) {
      return null;
    }
    final identity = privateIdentity(bare, member);
    if (identity.isEmpty) return null;
    return (room: bare, nick: nick, identity: identity);
  }

  void leave(String bare) {
    resetRoom(bare);
    _roomOccupants.add(
      localChat(bare, nick: '') ??
          GroupChat(roomJid: bare, nick: '', occupants: const []),
    );
  }

  void disconnect() {
    _policies.clear();
    _affiliationRequests.clear();
    _affiliations.clear();
    _roomOccupants.add(null);
  }

  /// True when we are a moderator in [roomJid] and the room advertises
  /// XEP-0425, so we can retract other people's messages.
  Future<bool> canModerate(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final state = await _stateFor(bare);
    if (state == null || !state.joined) return false;
    if (state.role != Role.moderator) return false;
    return _policies[bare]?.moderation ?? false;
  }

  /// Snapshot of what the self occupant may do in [roomJid].
  Future<RoomSelfCapabilities> selfCapabilities(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    return _roomCapabilities(bare, await _stateFor(bare));
  }

  RoomSelfCapabilities _roomCapabilities(String bare, RoomState? state) {
    final affiliation = state?.affiliation?.value ?? 'none';
    final role = state?.role?.value ?? 'none';
    final joined = state?.joined ?? false;
    final policy = _policies[bare];
    return RoomSelfCapabilities(
      affiliation: affiliation,
      role: role,
      joined: joined,
      privateNonAnonymous: policy?.privateNonAnonymous ?? false,
      allowPm: allowPrivateMessages(
        allowPmRaw: policy?.allowPm,
        selfRole: role,
      ),
      canInvite: canInviteToRoom(
        joined: joined,
        membersOnly: policy?.membersOnly,
        allowInvites: policy?.allowInvites ?? false,
        selfRole: role,
      ),
      canChangeSubject:
          joined &&
          (state?.role == Role.moderator || (policy?.changeSubject ?? false)),
    );
  }

  /// Gajim kick: set role to `none` (does not ban).
  Future<bool> kickOccupant(String roomJid, Occupant occupant) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await selfCapabilities(bare);
    if (!caps.canKick(occupant)) {
      return false;
    }
    if (occupant.nick.isEmpty) return false;
    return _setRole(bare, occupant.nick, 'none');
  }

  /// Gajim ban: set affiliation to `outcast` (needs a real bare JID).
  Future<bool> banOccupant(
    String roomJid,
    Occupant occupant, {
    String? reason,
  }) => setOccupantAffiliation(roomJid, occupant, 'outcast', reason: reason);

  /// Grant (`participant`) or revoke (`visitor`) voice — Gajim mod menu.
  Future<bool> setOccupantVoice(
    String roomJid,
    Occupant occupant, {
    required bool grant,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await selfCapabilities(bare);
    if (!caps.canChangeRole(occupant)) {
      return false;
    }
    if (occupant.nick.isEmpty || !occupant.isOnline) return false;
    return _setRole(bare, occupant.nick, grant ? 'participant' : 'visitor');
  }

  /// Change affiliation (Make Owner / Admin / Member / Revoke Member).
  Future<bool> setOccupantAffiliation(
    String roomJid,
    Occupant occupant,
    String affiliation, {
    String? reason,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await selfCapabilities(bare);
    final real = occupant.realJid;
    if (real == null || real.isEmpty) return false;
    if (!caps.canChangeAffiliation(occupant, affiliation)) {
      return false;
    }
    return _setAffiliation(bare, real, affiliation, reason: reason);
  }

  /// Only admins and owners grant membership before a mediated invitation.
  Future<bool> prepareInvite(String bare, JID invitee) async {
    final caps = await selfCapabilities(bare);
    if (!caps.canInvite) throw MUCRequestException('forbidden');
    if (!isMembersOnly(bare) ||
        (caps.affiliation != 'admin' && caps.affiliation != 'owner')) {
      return true;
    }
    return _setAffiliation(bare, invitee.toBare().toString(), 'member');
  }

  /// `muc#admin` set affiliation (Conversations `setAffiliation`).
  Future<bool> _setAffiliation(
    String roomJid,
    String userBareJid,
    String affiliation, {
    String? reason,
  }) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final user = JID.fromString(userBareJid).toBare().toString();
    final result = await _request(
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
    affiliationsChanged(bare);
    return true;
  }

  /// Gajim Outcasts: `muc#admin` get affiliation=outcast (on demand).
  Future<List<Occupant>> fetchOutcasts(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await selfCapabilities(bare);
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
    final caps = await selfCapabilities(bare);
    if (!caps.canManageOutcasts) return false;
    return _setAffiliation(bare, userBareJid, 'outcast', reason: reason);
  }

  /// Unban: affiliation → `none` (Gajim remove from outcast list).
  Future<bool> unbanJid(String roomJid, String userBareJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final caps = await selfCapabilities(bare);
    if (!caps.canManageOutcasts) return false;
    return _setAffiliation(bare, userBareJid, 'none');
  }

  /// `muc#admin` set role (Conversations `setRole`).
  Future<bool> _setRole(String roomJid, String nick, String role) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    return await _request(
          mucRequest(bare, mucAdminSetRoleQuery(nick: nick, role: role)),
        ) !=
        null;
  }

  // Owner/admin affiliation is known from self-presence even if disco fails.
  // For other occupants, wait for the room's anonymity policy.
  bool? _showAffiliates(String bare, RoomState state) {
    final policy = _policies[bare]?.nonAnonymous;
    final visible = canSeeRoomMemberJids(
      nonAnonymous: policy == true,
      selfAffiliation: state.affiliation?.value ?? 'none',
    );
    return visible || policy != null ? visible : null;
  }

  /// Display and persistence use the same snapshot. Encryption always uses
  /// [cryptoMembers], which requires a fresh, complete affiliation list.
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
        : savedMembers(bare);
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

  Future<List<Occupant>> displayMembers(String roomJid) async =>
      (await chatForDisplay(roomJid))?.occupants ?? const [];

  List<Occupant> savedMembers(String roomJid) =>
      List<Occupant>.of(_savedMembers[roomCacheKey(roomJid)] ?? const []);

  Future<GroupChat?> chatForDisplay(String roomJid) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final state = await _stateFor(bare);
    return state == null
        ? localChat(bare, nick: '')
        : _roomSnapshot(bare, state).chat;
  }

  /// Offline snapshot from the persisted roster (paint before join/disco).
  GroupChat? localChat(String roomJid, {required String nick}) {
    final bare = JID.fromString(roomJid).toBare().toString();
    final saved = savedMembers(bare);
    if (saved.isEmpty) return null;
    return GroupChat(
      roomJid: bare,
      nick: nick,
      occupants: saved,
      joined: false,
      canSeeMemberJids: roomRosterHasRealJids(saved),
    );
  }

  /// Loads display rosters saved by [onRoster], never reader identities.
  void restore(Map<String, String> jsonByBareJid) {
    _unsavedRosters.clear();
    _savedMembers
      ..clear()
      ..addAll({
        for (final entry in jsonByBareJid.entries)
          entry.key.trim().toLowerCase(): decodeRoomMembers(entry.value),
      });
  }

  /// Only a complete, current affiliation list can supply encryption targets.
  Future<List<Occupant>> cryptoMembers(String bare, RoomState state) async {
    if (!state.joined || !isPrivateNonAnonymous(bare)) return const [];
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
    final online = state.members.values.map(Occupant.from).toList();
    return mergeRoomMembers(affiliation: affiliation.members, online: online);
  }

  /// After join/disco: fetch affiliations when we can see real JIDs
  /// (non-anonymous, or owner/admin) or when private+non-anonymous (OMEMO).
  Future<void> refresh(String roomJid, {bool force = true}) async {
    final bare = JID.fromString(roomJid).toBare().toString();
    final started = _epoch();
    final state = await _stateFor(bare);
    if (started != _epoch() || state == null || !state.joined) return;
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

  void affiliationsChanged(String bare) {
    _clearRoomAffiliations(bare);
    unawaited(refresh(bare));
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
      final result = await _request(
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

  /// Subscribe before reading so a late initial read cannot replace a newer
  /// roster or permissions update.
  Stream<GroupChat?> occupants(String roomJid) => Stream.multi((out) {
    final bare = JID.fromString(roomJid).toBare().toString();
    var updated = false;
    final sub = _roomOccupants.stream.listen((chat) {
      if (chat != null && chat.roomJid != bare) return;
      updated = true;
      out.add(chat ?? localChat(bare, nick: ''));
    }, onDone: out.close);
    out.onCancel = sub.cancel;
    chatForDisplay(bare).then((chat) {
      if (!updated) out.add(chat);
    }, onError: out.addError);
  });

  Future<void> publishRoomState(XmppEvent event) async {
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
      return refresh(bare, force: false);
    }
    await _emitRoomState(bare);
  }

  Future<void> _emitRoomState(String bare) async {
    final started = _epoch();
    final state = await _stateFor(bare);
    if (state == null || started != _epoch() || _roomOccupants.isClosed) {
      return;
    }
    _publishSnapshot(bare, state);
  }

  void _publishSnapshot(String bare, RoomState state) {
    final (:chat, :persist) = _roomSnapshot(bare, state);
    _roomOccupants.add(chat);
    if (!persist) return;
    final key = roomCacheKey(bare);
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
      await onRoster?.call(chat);
    } catch (error, stack) {
      // Keep the current roster usable and retry on the next complete snapshot.
      if (identical(_savedMembers[key], chat.occupants)) {
        _unsavedRosters.add(key);
      }
      _log.warning('Cannot save room members', error, stack);
    }
  }
}
