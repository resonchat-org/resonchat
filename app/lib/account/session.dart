// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/account/connection_status.dart';
import 'package:resonchat/domain/account/status_sharing.dart';
import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/prefs_database.dart';

enum SessionUpdate { reactions, blockedContacts }

abstract interface class AccountSession {
  Future<void> setSharing(StatusSharing setting, bool enabled);
  CallService get calls;
  Account get account;
  ContactService get contacts;
  MessagingService messaging(String id, {SendOptions? options});
  Timeline timeline(String id);
  ConversationService get conversations;
  void updateAccount(StoredAccount account);
  ConnectionStatus get status;
  Stream<void> get changes;
  Stream<SessionUpdate> get updates;
  Future<bool> connect();
  void requestConnect();

  Future<void> dispose();
  Future<bool> publishDisplayName(String name);
  Future<bool> unregister();
}

extension SessionPrivacy on AccountSession {
  /// Apply preferences before the first presence or sync request.
  Future<void> loadSharing(PrefsDatabase prefs) async {
    for (final key in StatusSharing.values) {
      if (!key.appliesTo(account.protocol)) continue;
      await setSharing(key, await key.read(prefs));
    }
  }
}
