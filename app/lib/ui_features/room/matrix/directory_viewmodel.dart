// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';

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
    final result = await AsyncValue.guard(
      () => session.rooms.directoryPage(_query, previous),
    );
    if (!ref.mounted) return;
    state = (
      page: result.value ?? previous,
      loading: false,
      failed: result.hasError,
    );
  }

  List<String> get via => [session.rooms.aliasServer];
  Future<String?> join(String id) async =>
      (await session.contacts.openAddress(id, via: via)).chatKey;
}
