// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';

/// Inspect XEP-0045 status codes before MUCManager mutates its roster.
/// The normal manager still owns all presence and subject handling.
class RoomActivityManager extends XmppManagerBase {
  RoomActivityManager(this.lookup, this.save, this.blocked)
    : super('resonchat-room-activity');

  final Future<RoomState?> Function(String) lookup;
  final Future<void> Function(String, List<RoomActivity>) save;
  final bool Function(String) blocked;

  @override
  Future<bool> isSupported() async => true;

  @override
  List<StanzaHandler> getIncomingStanzaHandlers() => [
    StanzaHandler(
      stanzaTag: 'presence',
      tagName: 'x',
      tagXmlns: mucUserXmlns,
      priority: presenceExtensionPriority + 1,
      callback: _observe,
    ),
    StanzaHandler(
      stanzaTag: 'message',
      priority: messageExtensionPriority + 1,
      callback: _observe,
    ),
  ];

  Future<StanzaHandlerData> _observe(
    Stanza stanza,
    StanzaHandlerData state,
  ) async {
    try {
      if (stanza.tag == 'message' &&
          (state.extensions.get<MAMData>() != null ||
              stanza.attributes['type'] != 'groupchat' ||
              (stanza.firstTag('subject') == null &&
                  stanza.firstTag('x', xmlns: mucUserXmlns) == null))) {
        return state;
      }
      final raw = stanza.attributes['from'];
      if (raw is! String) return state;
      final from = JID.fromString(raw);
      final bare = from.toBare().toString();
      if (blocked(bare)) return state;
      final room = await lookup(bare);
      if (room == null) return state;
      final events = xmppRoomActivity(stanza, room, from);
      if (events.isNotEmpty) await save(bare, events);
    } catch (error, stack) {
      logger.warning('Could not record room activity', error, stack);
    }
    return state;
  }
}

List<RoomActivity> xmppRoomActivity(Stanza stanza, RoomState room, JID from) {
  final event = _stateChange(stanza, room, from);
  if (event == null) return const [];
  // An explicit none → admin grants membership and a role together.
  // A missing previous occupant only tells us someone came online.
  return [
    if (event.kind == RoomActivityKind.admin &&
        room.members[from.resource]?.affiliation == Affiliation.none)
      RoomActivity(RoomActivityKind.joined, event.at, name: event.name),
    event,
  ];
}

RoomActivity? _stateChange(Stanza stanza, RoomState room, JID from) {
  // The first subject closes the join handshake, including the initial roster.
  if (!room.joined ||
      from.toBare() != room.roomJid ||
      stanza.firstTag('delay', xmlns: delayedDeliveryXmlns) != null) {
    return null;
  }
  final x = stanza.firstTag('x', xmlns: mucUserXmlns);
  final codes =
      x?.findTags('status').map((s) => s.attributes['code']).toSet() ?? {};
  final nick = from.resource;
  final type = stanza.attributes['type'];
  final at = DateTime.now();
  if (stanza.tag == 'message') {
    if (type != 'groupchat') return null;
    final subject = stanza.firstTag('subject')?.innerText();
    if (subject != null &&
        stanza.firstTag('thread') == null &&
        subject != (room.subject ?? '')) {
      return RoomActivity(
        subject.trim().isEmpty
            ? RoomActivityKind.topicCleared
            : RoomActivityKind.topic,
        at,
        value: subject,
      );
    }
    if (nick.isEmpty &&
        codes.any(const {'104', '170', '171', '172', '173', '174'}.contains)) {
      return RoomActivity(RoomActivityKind.settings, at);
    }
    return null;
  }
  if (stanza.tag != 'presence' || nick.isEmpty || x == null) return null;
  final self = codes.contains('110');
  final item = x.firstTag('item');
  final old = room.members[nick];
  RoomActivity member(RoomActivityKind kind) =>
      RoomActivity(kind, at, name: nick);
  if (type == 'unavailable') {
    if (nick == room.nick && x.firstTag('destroy') != null) {
      return RoomActivity(RoomActivityKind.destroyed, at);
    }
    if (!self && old == null) return null;
    final next = item?.attributes['nick'];
    if (codes.contains('303') &&
        next is String &&
        next.isNotEmpty &&
        next != nick) {
      return RoomActivity(
        RoomActivityKind.renamed,
        at,
        name: nick,
        value: next,
      );
    }
    if (codes.contains('301')) return member(RoomActivityKind.banned);
    if (codes.contains('321') && item?.attributes['affiliation'] == 'none') {
      return member(RoomActivityKind.left);
    }
    if (codes.any(const {'307', '321', '322'}.contains)) {
      return member(RoomActivityKind.kicked);
    }
    return self || codes.contains('332')
        ? null
        : member(RoomActivityKind.offline);
  }
  if (type != null || item == null) return null;
  final role = item.attributes['role'];
  final affiliation = item.attributes['affiliation'];
  if (role == 'none' || role == null || affiliation == null) return null;
  if (old == null) return self ? null : member(RoomActivityKind.online);
  if (old.affiliation.value != affiliation) {
    return switch (affiliation) {
      'owner' => member(RoomActivityKind.owner),
      'admin' => member(RoomActivityKind.admin),
      'member' when old.affiliation == Affiliation.none => member(
        RoomActivityKind.joined,
      ),
      'member' => member(RoomActivityKind.member),
      'none' => member(RoomActivityKind.left),
      _ => null,
    };
  }
  if (old.role.value == role) return null;
  return switch (role) {
    'moderator' => member(RoomActivityKind.moderator),
    'participant' => member(RoomActivityKind.participant),
    'visitor' => member(RoomActivityKind.visitor),
    _ => null,
  };
}

/// Only availability expires. Schedule one wakeup for the nearest expiry
/// so an idle transcript updates without polling.
Stream<List<RoomActivity>> visibleRoomActivity(
  Stream<List<RoomActivity>> log, {
  DateTime Function() now = DateTime.now,
}) => Stream.multi((out) {
  const lifetime = Duration(hours: 1);
  Timer? timer;
  var entries = const <RoomActivity>[];
  void emit() {
    timer?.cancel();
    final cutoff = now().subtract(lifetime);
    Duration? next;
    final visible = <RoomActivity>[];
    for (final event in entries) {
      if (event.kind == RoomActivityKind.online ||
          event.kind == RoomActivityKind.offline) {
        final remaining = event.at.difference(cutoff);
        if (remaining <= Duration.zero) continue;
        if (next == null || remaining < next) next = remaining;
      }
      visible.add(event);
    }
    out.add(visible);
    if (next != null) timer = Timer(next, emit);
  }

  final sub = log.listen(
    (events) {
      entries = events;
      emit();
    },
    onError: out.addError,
    onDone: out.close,
  );
  out.onCancel = () {
    timer?.cancel();
    return sub.cancel();
  };
});
