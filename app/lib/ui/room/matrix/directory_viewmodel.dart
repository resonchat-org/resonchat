// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';

typedef DirectoryPage = ({
  String query,
  List<mx.PublishedRoomsChunk> rooms,
  String? next,
});
final matrixDirectoryProvider = AsyncNotifierProvider.autoDispose
    .family<MatrixDirectoryViewModel, DirectoryPage, MatrixSession>(
      MatrixDirectoryViewModel.new,
    );

class MatrixDirectoryViewModel
    extends AutoDisposeFamilyAsyncNotifier<DirectoryPage, MatrixSession> {
  bool _disposed = false;
  @override
  Future<DirectoryPage> build(MatrixSession arg) {
    ref.onDispose(() => _disposed = true);
    return _fetch('');
  }

  Future<DirectoryPage> _fetch(String query, [DirectoryPage? previous]) async {
    final page = await arg.client.queryPublicRooms(
      filter: query.isEmpty
          ? null
          : mx.PublicRoomQueryFilter(genericSearchTerm: query),
      since: previous?.next,
      limit: 30,
    );
    final byId = {
      for (final room in previous?.rooms ?? const <mx.PublishedRoomsChunk>[])
        room.roomId: room,
      for (final room in page.chunk) room.roomId: room,
    };
    return (
      query: query,
      rooms: byId.values.toList(),
      next: page.nextBatch == previous?.next ? null : page.nextBatch,
    );
  }

  String _query = '';
  Future<void> load({String? search}) async {
    if (state.isLoading) return;
    if (search != null) _query = search.trim();
    final previous = search == null ? state.valueOrNull : null;
    const loading = AsyncLoading<DirectoryPage>();
    state = previous == null
        ? loading
        : loading.copyWithPrevious(AsyncData(previous));
    final result = await AsyncValue.guard(() => _fetch(_query, previous));
    if (_disposed) return;
    state = previous != null && result.hasError
        ? result.copyWithPrevious(AsyncData(previous))
        : result;
  }

  List<String> get via => [arg.client.userID!.domain!];
  Future<String?> join(String id) async =>
      (await arg.contacts.openAddress(id, via: via)).chatKey;
}
