// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/matrix/spaces.dart';

typedef SpaceScope = ({MatrixSession session, String? id});
typedef SpaceChildInfo = ({String? name, bool requiresApproval});
typedef SpaceHierarchy = Map<String, SpaceChildInfo>;

final matrixSpacesProvider = NotifierProvider.autoDispose
    .family<MatrixSpacesViewModel, SpaceHierarchy, SpaceScope>(
      MatrixSpacesViewModel.new,
    );

class MatrixSpacesViewModel
    extends AutoDisposeFamilyNotifier<SpaceHierarchy, SpaceScope> {
  MatrixSession get session => arg.session;
  bool _disposed = false;

  @override
  SpaceHierarchy build(SpaceScope arg) {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    if (arg.id case final id?) _loadHierarchy(id);
    return const {};
  }

  Future<void> _loadHierarchy(String id) async {
    final seen = <String?>{};
    String? token;
    try {
      while (!_disposed && seen.add(token)) {
        final page = await session.client.getSpaceHierarchy(
          mx.RoomId(id),
          maxDepth: 1,
          from: token,
        );
        if (_disposed) return;
        state = {
          ...state,
          for (final child in page.rooms)
            child.roomId: (
              name: child.name,
              requiresApproval:
                  child.joinRule == 'knock' ||
                  child.joinRule == 'knock_restricted',
            ),
        };
        token = page.nextBatch;
        if (token == null) return;
      }
    } catch (_) {
      // Inaccessible children remain navigable by their state links.
    }
  }

  Iterable<mx.Room> get spaces => session.client.rooms.where(
    (r) => r.isSpace && r.membership == mx.Membership.join,
  );
  List<mx.Room> destinations(mx.Room space, String id) => spaces
      .where((target) => target.id != space.id && SpaceLinks(target).canAdd(id))
      .toList();
  List<mx.Room> candidates(mx.Room space) {
    final links = SpaceLinks(space);
    return session.client.rooms
        .where(
          (room) =>
              room.membership == mx.Membership.join &&
              !room.isDirectChat &&
              links.canAdd(room.id),
        )
        .toList();
  }

  Future<String> create(String name, mx.Room? parent) async {
    final id = await session.client.createSpace(
      name: name,
      visibility: mx.Visibility.private,
    );
    if (session.room(id)?.membership != mx.Membership.join) {
      await session.client
          .waitForRoomInSync(id, join: true)
          .timeout(const Duration(seconds: 30));
    }
    if (parent != null) {
      try {
        final links = SpaceLinks(parent);
        await links.add(id);
        await links.setParent(session.rooms.room(id), true);
      } catch (_) {
        throw const PartialSpaceChange();
      }
    }
    return id;
  }

  Future<String> join(String address, List<String>? via) async {
    if (!isMatrixRoomAddress(address)) throw const FormatException();
    final result = await session.contacts.openAddress(address, via: via);
    return result.chatKey ?? (throw const FormatException());
  }
}
