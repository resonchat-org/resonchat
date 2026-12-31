// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/conversation.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';

/// Drain resources in dependency order, reporting the first failure only
/// after network and database cleanup have also been attempted.
Future<void> closeSessionResources(
  List<FutureOr<void> Function()> steps,
) async {
  Object? failure;
  StackTrace? trace;
  for (final step in steps) {
    try {
      await step();
    } catch (error, stack) {
      failure ??= error;
      trace ??= stack;
    }
  }
  if (failure != null) Error.throwWithStackTrace(failure, trace!);
}

/// Account events that invalidate views independently of connection status.
enum SessionUpdate { reactions, blockedContacts }

/// Connects one account and exposes its messaging, contacts and call services.
abstract interface class AccountSession {
  /// Applies a sharing preference to this session.
  Future<void> setSharing(StatusSharing setting, bool enabled);
  Outbox get outbox;
  CallService get calls;
  Account get account;
  ContactService get contacts;

  /// Binds sending to conversation [id] using protocol-specific [options].
  MessagingService messaging(String id, {SendOptions? options});

  /// Opens the history interface for conversation [id] within this account.
  Timeline timeline(String id);
  ConversationService get conversations;

  /// Refreshes the stored configuration for the same local account.
  void updateAccount(StoredAccount account);
  ConnectionStatus get status;

  /// Signals that observers should read the session state again.
  Stream<void> get changes;

  /// Reports changes to reaction and block lists for interested views.
  Stream<SessionUpdate> get updates;

  /// Attempts a connection and returns whether login succeeded.
  Future<bool> connect();

  /// Schedules connection through the adapter without waiting for login.
  void requestConnect();

  /// Stops account activity and releases services before the hub closes
  /// storage.
  Future<void> dispose();
  Future<bool> publishDisplayName(String name);

  /// Requests server-side account deletion and returns false if unsupported.
  Future<bool> unregister();
}

extension SessionPrivacy on AccountSession {
  /// Apply preferences before the first presence or sync request.
  Future<void> loadSharing(GlobalDatabase prefs) async {
    for (final key in StatusSharing.values) {
      if (!key.appliesTo(account.protocol)) continue;
      await setSharing(key, await key.read(prefs));
    }
  }
}
