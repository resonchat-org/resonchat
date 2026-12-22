// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/ui_features/chats/chats_viewmodel.dart';

/// Add and open contacts for the selected account.
class ContactsViewModel extends Notifier<void> {
  @override
  void build() {}

  /// Roster + subscription for a typed bare JID (same path as chat-list add).
  Future<OpenChatResult> addContactByJid(String raw, {String? accountId}) {
    return ref
        .read(chatsViewModelProvider.notifier)
        .startChat(raw, accountId: accountId);
  }

  Future<String?> openContact(AccountContact row) async =>
      accountHub.session(row.account.id)?.contacts.openContact(row);
}

final contactsViewModelProvider = NotifierProvider<ContactsViewModel, void>(
  ContactsViewModel.new,
);
