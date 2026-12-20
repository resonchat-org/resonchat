// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/encryption/utils/key_verification.dart';

import 'package:resonchat/protocols/matrix/contacts.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/state/providers.dart';

typedef MatrixVerification = ({MatrixSession session, KeyVerification request});

final matrixVerificationsProvider = StreamProvider<List<MatrixVerification>>((
  ref,
) {
  final sessions = ref.watch(activeSessionsProvider).whereType<MatrixSession>();
  return mergeAccountRows<MatrixVerification>(
    sessions.map(
      (s) => s.rooms.watchRooms(
        () => [
          for (final request in s.pendingVerifications)
            (session: s, request: request),
        ],
      ),
    ),
    (a, b) => a.request.userId.compareTo(b.request.userId),
  );
});

final matrixJoinRequestsProvider = StreamProvider<List<MatrixJoinRequest>>((
  ref,
) {
  final sessions = ref.watch(activeSessionsProvider).whereType<MatrixSession>();
  return mergeAccountRows<MatrixJoinRequest>(
    sessions.map((s) => s.contacts.watchJoinRequests()),
    (a, b) => a.member.id.compareTo(b.member.id),
  );
});
