// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

/// Only traverse spaces known to this account. Existing cycles must terminate.
bool wouldCycle(
  String parent,
  String child,
  Iterable<String> Function(String) children,
) {
  final seen = <String>{};
  final todo = [child];
  while (todo.isNotEmpty) {
    final id = todo.removeLast();
    if (id == parent) return true;
    if (seen.add(id)) todo.addAll(children(id));
  }
  return false;
}

class PartialSpaceChange implements Exception {
  const PartialSpaceChange();
}

class SpaceLinks {
  SpaceLinks(this.space);
  final mx.Room space;
  mx.Client get client => space.client;
  static const childType = mx.EventTypes.SpaceChild;
  static const parentType = mx.EventTypes.SpaceParent;

  bool canAdd(String id) {
    if (!space.isSpace ||
        !space.canChangeStateEvent(childType) ||
        space.spaceChildren.any((c) => c.roomId == id)) {
      return false;
    }
    return !wouldCycle(space.id, id, (key) {
      final room = client.getRoomById(mx.RoomId(key));
      if (room == null || !room.isSpace) return const [];
      return room.spaceChildren.map((e) => e.roomId).whereType<String>();
    });
  }

  Future<void> add(String id, {bool suggested = false}) async {
    if (!canAdd(id)) throw StateError('Invalid space link');
    await client.setRoomStateWithKey(space.id, childType, id, {
      'via': [client.userID!.domain!],
      if (suggested) 'suggested': true,
    });
  }

  Future<void> update(String id, Map<String, Object?> fields) async {
    if (!space.canChangeStateEvent(childType)) throw StateError('No access');
    final current = await client.getRoomStateWithKey(space.id, childType, id);
    if (current['via'] is! List || (current['via'] as List).isEmpty) {
      throw StateError('Removed link');
    }
    await client.setRoomStateWithKey(space.id, childType, id, {
      ...current,
      ...fields,
    });
  }

  Future<void> order(List<String> ids) async {
    var changed = false;
    try {
      for (final (index, id) in ids.indexed) {
        final order = index.toString().padLeft(10, '0');
        if (space.getState(childType, id)?.content['order'] == order) continue;
        await update(id, {'order': order});
        changed = true;
      }
    } catch (_) {
      if (changed) throw const PartialSpaceChange();
      rethrow;
    }
  }

  Future<void> setParent(mx.Room child, bool enabled) async {
    if (!child.canChangeStateEvent(parentType)) throw StateError('No access');
    await client.setRoomStateWithKey(
      child.id,
      parentType,
      space.id,
      enabled
          ? {
              'via': [client.userID!.domain!],
            }
          : {},
    );
  }

  Future<void> remove(String id) async {
    await client.setRoomStateWithKey(space.id, childType, id, {});
    final child = client.getRoomById(mx.RoomId(id));
    if (child != null &&
        child.canChangeStateEvent(parentType) &&
        child.spaceParents.any((p) => p.roomId == space.id)) {
      try {
        await setParent(child, false);
      } catch (_) {
        throw const PartialSpaceChange();
      }
    }
  }

  Future<void> move(String id, mx.Room target) async {
    final dest = SpaceLinks(target);
    final child = client.getRoomById(mx.RoomId(id));
    if (child == null || child.membership != mx.Membership.join) {
      throw StateError('Unknown room');
    }
    final suggested =
        space.getState(childType, id)?.content['suggested'] == true;
    await dest.add(id, suggested: suggested);
    // Keep the old link intact if the destination cannot be established.
    try {
      if (child.canChangeStateEvent(parentType) &&
          child.spaceParents.any((p) => p.roomId == space.id)) {
        await dest.setParent(child, true);
      }
      await remove(id);
    } catch (_) {
      throw const PartialSpaceChange();
    }
  }
}
