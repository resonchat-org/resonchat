// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/database.dart';

/// One instance per protocol. Connection scheduling is protocol specific.
abstract interface class Protocol {
  ProtocolId get id;
  Future<AccountSession> openSession(
    StoredAccount account,
    AppDatabase db,
    ConversationVisibility visibility,
  );
  Future<void> start();
  void setForeground(bool foreground);
  void dispose();
}
