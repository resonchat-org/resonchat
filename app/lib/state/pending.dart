// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/state/matrix/pending.dart';
import 'package:resonchat/state/providers.dart';

final subscriptionRequestsProvider = StreamProvider<List<ContactRequest>>((
  ref,
) {
  final sessions = ref.watch(activeSessionsProvider);
  return mergeAccountRows<ContactRequest>(
    sessions.map((s) => s.contacts.watchRequests()),
    (a, b) => b.askedAt.compareTo(a.askedAt),
  );
});

final roomInvitationsProvider = StreamProvider<List<GroupInvitation>>((ref) {
  final sessions = ref.watch(activeSessionsProvider);
  return mergeAccountRows<GroupInvitation>(
    sessions.map((s) => s.contacts.watchInvitations()),
    (a, b) => b.invitedAt.compareTo(a.invitedAt),
  );
});

/// Incoming subscription requests plus room invitations.
///
/// Outgoing requests are waiting on the other person, so they do not count.
final actionablePendingCountProvider = Provider<int>((ref) {
  final requests =
      ref.watch(subscriptionRequestsProvider).asData?.value ?? const [];
  final invites = ref.watch(roomInvitationsProvider).asData?.value ?? const [];
  var incoming = 0;
  for (final row in requests) {
    if (!row.outgoing) incoming++;
  }
  return incoming +
      invites.length +
      (ref.watch(matrixJoinRequestsProvider).asData?.value.length ?? 0) +
      (ref.watch(matrixVerificationsProvider).asData?.value.length ?? 0);
});
