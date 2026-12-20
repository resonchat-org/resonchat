// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/encryption.dart';

/// Privacy preference toggles for Settings.
class SettingsUiState {
  const SettingsUiState({
    this.deliveryReceipts,
    this.readReceipts,
    this.chatStates,
    this.peertransAdminsOnly = false,
    this.automaticDeletion = AutomaticMessageDeletion.never,
  });

  final bool? deliveryReceipts;
  final bool? readReceipts;
  final bool? chatStates;
  final bool peertransAdminsOnly;
  final AutomaticMessageDeletion automaticDeletion;

  SettingsUiState copyWith({
    bool? deliveryReceipts,
    bool? readReceipts,
    bool? chatStates,
    bool? peertransAdminsOnly,
    AutomaticMessageDeletion? automaticDeletion,
  }) {
    return SettingsUiState(
      deliveryReceipts: deliveryReceipts ?? this.deliveryReceipts,
      readReceipts: readReceipts ?? this.readReceipts,
      chatStates: chatStates ?? this.chatStates,
      peertransAdminsOnly: peertransAdminsOnly ?? this.peertransAdminsOnly,
      automaticDeletion: automaticDeletion ?? this.automaticDeletion,
    );
  }
}

class SettingsViewModel extends Notifier<SettingsUiState> {
  @override
  SettingsUiState build() {
    Future.microtask(() async {
      final db = ref.read(accountHubProvider).firstXmppSession?.db;
      final prefs = ref.read(prefsDatabaseProvider);
      final delivery = await prefs.sendDeliveryReceiptsEnabled();
      final receipts = await prefs.sendReadReceiptsEnabled();
      final states = await prefs.sendChatStatesEnabled();
      final peertransAdmins = await db?.peertransAdminsOnly();
      final deletion = await loadAutomaticMessageDeletion(prefs);
      state = state.copyWith(
        deliveryReceipts: state.deliveryReceipts ?? delivery,
        readReceipts: state.readReceipts ?? receipts,
        chatStates: state.chatStates ?? states,
        peertransAdminsOnly: peertransAdmins,
        automaticDeletion: deletion,
      );
    });
    return const SettingsUiState();
  }

  Future<void> setGlobalEncryption(Track track) async {
    await ref.read(prefsDatabaseProvider).setGlobalTrack(track);
    ref.invalidate(globalTrackProvider);
  }

  Future<void> setDeliveryReceipts(bool value) async {
    state = state.copyWith(deliveryReceipts: value);
    // Global privacy toggle — every account / every chat.
    for (final session in accountHub.xmppSessions) {
      session.xmpp.sendDeliveryReceipts = value;
    }
    await ref.read(prefsDatabaseProvider).setSendDeliveryReceipts(value);
  }

  Future<void> setReadReceipts(bool value) async {
    state = state.copyWith(readReceipts: value);
    for (final session in accountHub.xmppSessions) {
      session.xmpp.sendReadReceipts = value;
    }
    for (final session in accountHub.sessions.whereType<MatrixSession>()) {
      session.client.receiptsPublicByDefault = value;
    }
    await ref.read(prefsDatabaseProvider).setSendReadReceipts(value);
  }

  Future<void> setChatStates(bool value) async {
    state = state.copyWith(chatStates: value);
    for (final session in accountHub.xmppSessions) {
      session.xmpp.sendTypingNotifications = value;
    }
    for (final session in accountHub.sessions.whereType<MatrixSession>()) {
      session.sendTypingNotifications = value;
    }
    await ref.read(prefsDatabaseProvider).setSendChatStates(value);
  }

  Future<void> setPeertransAdminsOnly(bool value) async {
    state = state.copyWith(peertransAdminsOnly: value);
    for (final session in accountHub.xmppSessions) {
      await session.db.setPeertransAdminsOnly(value);
    }
  }

  /// Conversations-style global retention; sweeps immediately on change.
  Future<void> setAutomaticMessageDeletion(
    AutomaticMessageDeletion value,
  ) async {
    state = state.copyWith(automaticDeletion: value);
    await saveAutomaticMessageDeletion(
      value,
      prefs: ref.read(prefsDatabaseProvider),
    );
    await expireOldMessagesAcrossAccounts(setting: value);
  }
}

final settingsViewModelProvider =
    NotifierProvider<SettingsViewModel, SettingsUiState>(SettingsViewModel.new);
