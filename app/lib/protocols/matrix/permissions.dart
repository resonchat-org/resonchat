// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

/// Top-level moderation limits and per-event overrides share the same scale.
int requiredPower(Map<String, Object?> content, String key) {
  if (!key.startsWith('m.')) {
    return content[key] as int? ?? (key == 'invite' ? 0 : 50);
  }
  final events = content['events'] as Map?;
  final message =
      key == mx.EventTypes.Message ||
      key == mx.EventTypes.Encrypted ||
      key == mx.EventTypes.Reaction;
  return events?[key] as int? ??
      content[message ? 'events_default' : 'state_default'] as int? ??
      (message ? 0 : 50);
}

Map<String, Object?> updatePower(
  Map<String, Object?> content,
  String key,
  int level,
  int own,
) {
  if (level < 0 || level > own || requiredPower(content, key) > own) {
    throw ArgumentError.value(level);
  }
  if (!key.startsWith('m.')) return {...content, key: level};
  return {
    ...content,
    'events': {...?content['events'] as Map?, key: level},
  };
}

Future<void> setRequiredPower(
  mx.Room room,
  String key,
  int previous,
  int level,
) async {
  const type = mx.EventTypes.RoomPowerLevels;
  final current = await room.client.getRoomStateWithKey(room.id, type, '');
  if (!room.canChangePowerLevel || requiredPower(current, key) != previous) {
    throw StateError('Permissions changed');
  }
  await room.client.setRoomStateWithKey(
    room.id,
    type,
    '',
    updatePower(current, key, level, room.ownPowerLevel.level),
  );
}
