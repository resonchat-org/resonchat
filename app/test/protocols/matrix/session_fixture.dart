// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/domain/conversation/visibility.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';
import 'package:resonchat/persistence/global/stored_account.dart';
import 'package:resonchat/protocols/matrix/session.dart';

MatrixSession createMatrixSession(
  StoredAccount account,
  AccountDatabase db,
  ConversationVisibility visibility,
) {
  final store = DriftMatrixStore(db);
  final network = mx.FakeMatrixApi();
  final client = mx.Client(
    account.id,
    httpClient: network,
    database: MatrixDatabase(account.id, store),
  );
  client.rooms.add(
    mx.Room(id: const mx.RoomId('!room:example.org'), client: client),
  );
  return MatrixSession(account, client, network, store, visibility);
}

/// Apply a sync event to an in-memory fixture without connecting to a server.
void applyMatrixState(mx.Room room, mx.StrippedStateEvent event) {
  // ignore: invalid_use_of_internal_member
  room.setState(event);
}
