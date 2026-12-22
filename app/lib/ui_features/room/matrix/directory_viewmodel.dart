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
typedef DirectoryState = ({DirectoryPage? page, bool loading, bool failed});

final matrixDirectoryProvider = NotifierProvider.autoDispose
    .family<MatrixDirectoryViewModel, DirectoryState, MatrixSession>(
      MatrixDirectoryViewModel.new,
    );

class MatrixDirectoryViewModel extends Notifier<DirectoryState> {
  MatrixDirectoryViewModel(this.session);
  final MatrixSession session;

  @override
  DirectoryState build() {
    _request(null);
    return (page: null, loading: true, failed: false);
  }

  Future<DirectoryPage> _fetch(String query, [DirectoryPage? previous]) async {
    final page = await session.client.queryPublicRooms(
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
    if (state.loading) return;
    if (search != null) _query = search.trim();
    final previous = search == null ? state.page : null;
    state = (page: previous, loading: true, failed: false);
    await _request(previous);
  }

  // Keep already loaded rooms on a pagination error, but never carry them
  // into a new search or use their cursor when retrying that search.
  Future<void> _request(DirectoryPage? previous) async {
    final result = await AsyncValue.guard(() => _fetch(_query, previous));
    if (!ref.mounted) return;
    state = (
      page: result.value ?? previous,
      loading: false,
      failed: result.hasError,
    );
  }

  List<String> get via => [session.client.userID!.domain!];
  Future<String?> join(String id) async =>
      (await session.contacts.openAddress(id, via: via)).chatKey;
}
