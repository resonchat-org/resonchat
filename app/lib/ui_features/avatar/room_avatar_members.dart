// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/ui_core/theme/visual_hash.dart';

/// Rank each identity independently. Reordering a roster has no effect, and
/// adding a member can displace at most one photo. Keep only the best four.
List<T> roomAvatarMembers<T>(
  String roomId,
  Iterable<T> members,
  String Function(T) identity,
) {
  final selected = <({int rank, String id, T member})>[];
  for (final member in members) {
    final id = identity(member);
    if (id.isEmpty) continue;
    final rank = visualHash('$id\x00$roomId');
    var index = 0;
    for (final item in selected) {
      if (rank < item.rank ||
          (rank == item.rank && id.compareTo(item.id) <= 0)) {
        break;
      }
      index++;
    }
    if (index == 4 || (index < selected.length && selected[index].id == id)) {
      continue;
    }
    selected.insert(index, (rank: rank, id: id, member: member));
    if (selected.length > 4) selected.removeLast();
  }
  return [for (final item in selected) item.member];
}
