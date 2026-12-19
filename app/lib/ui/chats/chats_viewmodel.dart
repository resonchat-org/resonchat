// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';

class ChatsViewModel extends Notifier<void> {
  @override
  void build() {}

  Future<OpenChatResult> startChat(String raw, {String? accountId}) async {
    final session = accountId == null
        ? accountHub.primarySession
        : accountHub.session(accountId);
    if (session == null) return const OpenChatResult();
    return session.contacts.startChat(raw);
  }
}

final chatsViewModelProvider = NotifierProvider<ChatsViewModel, void>(
  ChatsViewModel.new,
);
