// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/messaging/room_activity.dart';

/// Only timeline state events belong here. Never turn the initial state
/// snapshot or a lazy-loaded member list into a batch of joins.
Iterable<RoomActivity> matrixRoomActivity(
  mx.Event event, {
  required bool Function(String) blocked,
}) sync* {
  if (event.stateKey == null ||
      event.redacted ||
      !event.status.isSynced ||
      blocked(event.senderId) ||
      blocked(event.stateKey!)) {
    return;
  }
  if (event.type == mx.EventTypes.RoomPowerLevels && event.stateKey == '') {
    final before = event.prevContent;
    if (before == null) return;
    final old = Map.of(before), current = Map.of(event.content);
    final a = old.remove('users'), b = current.remove('users');
    final users = a is Map ? a : const {};
    final updated = b is Map ? b : const {};
    final at = event.originServerTs.toLocal();
    for (final id in {...users.keys, ...updated.keys}) {
      if (id is! String || !id.startsWith('@') || blocked(id)) continue;
      final level = updated[id] ?? current['users_default'] ?? 0;
      if (level == (users[id] ?? old['users_default'] ?? 0) || level is! int) {
        continue;
      }
      final kind = switch (level) {
        100 => RoomActivityKind.admin,
        50 => RoomActivityKind.moderator,
        0 => RoomActivityKind.member,
        _ => RoomActivityKind.powerLevel,
      };
      yield RoomActivity(kind, at, name: id, value: level.toString());
    }
    if (!const DeepCollectionEquality().equals(old, current)) {
      yield RoomActivity(RoomActivityKind.permissions, at);
    }
    return;
  }
  final change = _stateChange(event);
  if (change != null) yield change;
}

RoomActivity? _stateChange(mx.Event event) {
  final key = event.stateKey!;
  final content = event.content;
  final previous = event.prevContent;
  final at = event.originServerTs.toLocal();
  String text(Object? value) => value is String ? value.trim() : '';

  if (event.type == mx.EventTypes.RoomMember) {
    if (!key.startsWith('@') || !key.contains(':')) return null;
    final before = previous?['membership'];
    final after = content['membership'];
    final self = event.senderId == key;
    final oldName = text(previous?['displayname']);
    final newName = text(content['displayname']);
    final name = after == 'join' && newName.isNotEmpty
        ? newName
        : oldName.isNotEmpty
        ? oldName
        : key;
    if (before == after) {
      if (after != 'join') return null;
      if (oldName != newName) {
        return RoomActivity(
          RoomActivityKind.renamed,
          at,
          name: oldName.isEmpty ? key : oldName,
          value: newName.isEmpty ? key : newName,
        );
      }
      return null;
    }
    final kind = switch (after) {
      'join' => RoomActivityKind.joined,
      'invite' => RoomActivityKind.invited,
      'knock' => RoomActivityKind.requested,
      'ban' => RoomActivityKind.banned,
      'leave' => switch (before) {
        'ban' => RoomActivityKind.unbanned,
        'invite' =>
          self
              ? RoomActivityKind.inviteDeclined
              : RoomActivityKind.inviteRevoked,
        'knock' =>
          self
              ? RoomActivityKind.requestWithdrawn
              : RoomActivityKind.requestDenied,
        _ => self ? RoomActivityKind.left : RoomActivityKind.kicked,
      },
      _ => null,
    };
    return kind == null ? null : RoomActivity(kind, at, name: name);
  }
  if (key.isNotEmpty) return null;
  RoomActivity? changed(
    String field,
    RoomActivityKind kind, {
    RoomActivityKind? cleared,
  }) {
    final value = text(content[field]);
    if (value == text(previous?[field])) return null;
    return RoomActivity(
      value.isEmpty ? cleared ?? kind : kind,
      at,
      value: cleared == null ? '' : value,
    );
  }

  return switch (event.type) {
    'm.room.name' => changed(
      'name',
      RoomActivityKind.roomName,
      cleared: RoomActivityKind.roomNameCleared,
    ),
    'm.room.topic' => changed(
      'topic',
      RoomActivityKind.topic,
      cleared: RoomActivityKind.topicCleared,
    ),
    'm.room.canonical_alias' => changed('alias', RoomActivityKind.address),
    'm.room.encryption' when content['algorithm'] is String => changed(
      'algorithm',
      RoomActivityKind.encrypted,
    ),
    'm.room.tombstone' when content['replacement_room'] is String => changed(
      'replacement_room',
      RoomActivityKind.upgraded,
    ),
    // The initial defaults are part of room creation, not changes.
    'm.room.join_rules'
        when previous != null &&
            (content['join_rule'] != previous['join_rule'] ||
                !const DeepCollectionEquality.unordered().equals(
                  content['allow'] ?? const [],
                  previous['allow'] ?? const [],
                )) =>
      RoomActivity(RoomActivityKind.joinRules, at),
    'm.room.guest_access' when previous != null => changed(
      'guest_access',
      RoomActivityKind.guestAccess,
    ),
    'm.room.history_visibility' when previous != null => changed(
      'history_visibility',
      RoomActivityKind.history,
    ),
    _ => null,
  };
}
