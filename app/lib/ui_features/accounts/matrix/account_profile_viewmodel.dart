// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/avatar/matrix/avatar_provider.dart';

typedef MatrixIdentity = ({String? name, Uri? avatar});
final matrixAccountProfileProvider = AsyncNotifierProvider.autoDispose
    .family<MatrixAccountProfileViewModel, MatrixIdentity, MatrixSession>(
      MatrixAccountProfileViewModel.new,
    );

class MatrixAccountProfileViewModel extends AsyncNotifier<MatrixIdentity> {
  MatrixAccountProfileViewModel(this.session);
  final MatrixSession session;

  @override
  Future<MatrixIdentity> build() async {
    return _refreshProfile();
  }

  Future<MatrixIdentity> _refreshProfile() async {
    final profile = await session.client.getUserProfile(
      session.account.userId,
      maxCacheAge: Duration.zero,
    );
    return (name: profile.displayname, avatar: profile.avatarUrl);
  }

  Future<void> publishAvatar(mx.MatrixFile file) async {
    await session.client.setAvatar(file);
    // Refresh the SDK profile before other avatar consumers look it up.
    final profile = await _refreshProfile();
    if (!ref.mounted) return;
    state = AsyncData(profile);
    ref.invalidate(
      matrixUserAvatarProvider((
        accountId: session.account.id,
        userId: session.account.userId,
      )),
    );
  }

  Future<String> startChat(String address) async {
    final result = await session.contacts.startChat(address);
    return result.chatKey ?? (throw const FormatException());
  }
}
