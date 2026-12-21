// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui/avatar/matrix/avatar_provider.dart';

typedef MatrixIdentity = ({String? name, Uri? avatar});
final matrixAccountProfileProvider = AsyncNotifierProvider.autoDispose
    .family<MatrixAccountProfileViewModel, MatrixIdentity, MatrixSession>(
      MatrixAccountProfileViewModel.new,
    );

class MatrixAccountProfileViewModel
    extends AutoDisposeFamilyAsyncNotifier<MatrixIdentity, MatrixSession> {
  bool _disposed = false;
  @override
  Future<MatrixIdentity> build(MatrixSession arg) async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    return _refreshProfile();
  }

  Future<MatrixIdentity> _refreshProfile() async {
    final profile = await arg.client.getUserProfile(
      arg.account.userId,
      maxCacheAge: Duration.zero,
    );
    return (name: profile.displayname, avatar: profile.avatarUrl);
  }

  Future<void> publishAvatar(mx.MatrixFile file) async {
    await arg.client.setAvatar(file);
    // Refresh the SDK profile before other avatar consumers look it up.
    final profile = await _refreshProfile();
    if (_disposed) return;
    state = AsyncData(profile);
    ref.invalidate(
      matrixUserAvatarProvider((
        accountId: arg.account.id,
        userId: arg.account.userId,
      )),
    );
  }

  Future<String> startChat(String address) async {
    final result = await arg.contacts.startChat(address);
    return result.chatKey ?? (throw const FormatException());
  }
}
