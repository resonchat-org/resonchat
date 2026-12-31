// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/global/stored_account.dart';

/// Creates account sessions and coordinates connections for one protocol.
abstract interface class Protocol {
  ProtocolId get id;

  /// Creates a session for [account] backed by the caller-owned [db].
  ///
  /// Use [visibility] to decide whether incoming activity targets an open
  /// conversation. The caller disposes the session before closing [db].
  Future<AccountSession> openSession(
    StoredAccount account,
    AccountDatabase db,
    ConversationVisibility visibility,
  );

  /// Starts protocol-wide services before sessions request connections.
  Future<void> start();

  /// Updates the connection scheduler when the app enters or leaves the
  /// foreground.
  void setForeground(bool foreground);

  /// Releases shared protocol resources after the last session closes.
  void dispose();
}
