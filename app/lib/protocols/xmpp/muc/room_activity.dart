// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/room_activity.dart';

/// Inspect XEP-0045 status codes before MUCManager mutates its roster.
/// The normal manager still owns all presence and subject handling.
class RoomActivityManager extends XmppManagerBase {
  RoomActivityManager(this.lookup, this.save, this.blocked)
    : super('resonchat-room-activity');

  final Future<RoomState?> Function(String) lookup;
  final Future<void> Function(String, RoomActivity) save;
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
      final event = xmppRoomActivity(stanza, room, from);
      if (event != null) await save(bare, event);
    } catch (error, stack) {
      logger.warning('Could not record room activity', error, stack);
    }
    return state;
  }
}

RoomActivity? xmppRoomActivity(Stanza stanza, RoomState room, JID from) {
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
    if (self && x.firstTag('destroy') != null) {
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
    if (codes.any(const {'307', '321', '322'}.contains)) {
      return member(RoomActivityKind.kicked);
    }
    return self || codes.contains('332') ? null : member(RoomActivityKind.left);
  }
  if (type != null || item == null) return null;
  final role = item.attributes['role'];
  final affiliation = item.attributes['affiliation'];
  if (role == 'none' || role == null || affiliation == null) return null;
  if (old == null) return self ? null : member(RoomActivityKind.joined);
  if (old.affiliation.value != affiliation) {
    return switch (affiliation) {
      'owner' => member(RoomActivityKind.owner),
      'admin' => member(RoomActivityKind.admin),
      'member' => member(RoomActivityKind.member),
      'none' => member(RoomActivityKind.unaffiliated),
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
