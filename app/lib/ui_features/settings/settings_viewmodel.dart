// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/encryption.dart';

class SettingsViewModel extends Notifier<AutomaticMessageDeletion> {
  @override
  AutomaticMessageDeletion build() {
    final prefs = ref.watch(globalDatabaseProvider);
    Future.microtask(() async {
      state = await loadAutomaticMessageDeletion(prefs);
    });
    return AutomaticMessageDeletion.never;
  }

  Future<void> setGlobalEncryption(Track track) async {
    await ref.read(globalDatabaseProvider).preferencesDao.setGlobalTrack(track);
    ref.invalidate(globalTrackProvider);
  }

  /// Conversations-style global retention; sweeps immediately on change.
  Future<void> setAutomaticMessageDeletion(
    AutomaticMessageDeletion value,
  ) async {
    state = value;
    await saveAutomaticMessageDeletion(
      value,
      prefs: ref.read(globalDatabaseProvider),
    );
    await expireOldMessagesAcrossAccounts(setting: value);
  }
}

final settingsViewModelProvider =
    NotifierProvider<SettingsViewModel, AutomaticMessageDeletion>(
      SettingsViewModel.new,
    );
