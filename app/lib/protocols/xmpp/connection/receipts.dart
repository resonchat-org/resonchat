// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';

/// One archive catch-up. A sent receipt can precede its request in the
/// archive. Match by bare JID but retain the full address for delivery.
class CatchUpReceipts {
  final _requests = <(JID, String), JID?>{};

  void request(JID from, String id) =>
      _requests.putIfAbsent((from.toBare(), id), () => from);

  void confirm(JID to, String id) => _requests[(to.toBare(), id)] = null;

  List<({JID to, String id})> takePending() {
    final pending = [
      for (final entry in _requests.entries)
        if (entry.value case final to?) (to: to, id: entry.key.$2),
    ];
    clear();
    return pending;
  }

  void clear() => _requests.clear();
}
