// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/protocols/xmpp/connection/receipts.dart';

enum ArchivePurpose { history, accountCatchUp, roomCatchUp }

/// Shared by the pages of a single pull, never by concurrent queries. Newest
/// pages may arrive first, so a later page must not replace a newer preview.
class ArchiveBatch {
  ArchiveBatch(this.purpose);

  final ArchivePurpose purpose;
  final receipts = CatchUpReceipts();
  final _alerts = <String, ({DateTime at, Future<void> Function() show})>{};
  final _missingTargets = <Future<void> Function()>[];

  /// Count-mode pages can deliver an own marker before the referenced row.
  void retryAfterPaging(Future<void> Function() retry) =>
      _missingTargets.add(retry);

  void notify(String chat, DateTime at, Future<void> Function() show) {
    if (purpose == ArchivePurpose.history) return;
    if (_alerts[chat]?.at.isAfter(at) ?? false) return;
    _alerts[chat] = (at: at, show: show);
  }

  void readThrough(String chat, DateTime at) {
    if (_alerts[chat]?.at.isAfter(at) == false) _alerts.remove(chat);
  }

  Future<void> finish(bool Function() isCurrent) async {
    for (final retry in _missingTargets) {
      if (!isCurrent()) break;
      await retry();
    }
    _missingTargets.clear();
    for (final alert in _alerts.values) {
      if (!isCurrent()) break;
      await alert.show();
    }
    _alerts.clear();
  }
}
