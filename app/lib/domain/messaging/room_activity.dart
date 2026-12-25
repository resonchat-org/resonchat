// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

enum RoomActivityKind {
  joined,
  left,
  online,
  offline,
  invited,
  inviteRevoked,
  inviteDeclined,
  requested,
  requestWithdrawn,
  requestDenied,
  kicked,
  banned,
  unbanned,
  renamed,
  owner,
  admin,
  member,
  moderator,
  participant,
  visitor,
  topic,
  topicCleared,
  roomName,
  roomNameCleared,
  settings,
  powerLevel,
  permissions,
  joinRules,
  history,
  guestAccess,
  address,
  upgraded,
  encrypted,
  destroyed,
}

/// Group timeline information, independent of message delivery and read state.
class RoomActivity {
  RoomActivity(this.kind, this.at, {String name = '', String value = ''})
    : name = _plain(name),
      value = _plain(value);

  final RoomActivityKind kind;
  final DateTime at;
  final String name, value;

  static String _plain(String raw) {
    final text = raw
        .replaceAll(
          RegExp(r'[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]'),
          ' ',
        )
        .trim();
    return text.length <= 256
        ? text
        : '${String.fromCharCodes(text.runes.take(255))}…';
  }
}
