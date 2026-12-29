// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' show min;

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/timeline.dart' show HistoryPage;
import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';

final _log = Logger('MessageArchive');

/// MAM queries for one connection. Results enter the normal inbound pipeline.
class MessageArchive {
  MessageArchive(
    this._manager,
    JID account, {
    required this.accountAvailable,
    required this.isCurrent,
  }) : _account = account.toBare();

  final MessageArchiveManagementManager _manager;
  final JID _account;
  final bool accountAvailable;
  final bool Function() isCurrent;
  static const int _pageSize = 50;

  Future<int?> fetchHistory(JID chat, {bool group = false}) async =>
      (await fetchOlderHistory(chat, group: group))?.count;

  /// A room has its own archive even when the account has none. After the
  /// first page the RSM cursor replaces the exclusive timestamp bound.
  Future<HistoryPage?> fetchOlderHistory(
    JID chat, {
    required bool group,
    DateTime? end,
    String? beforeId,
  }) async {
    if (!isCurrent() || (!group && !accountAvailable)) return null;
    final cursor = beforeId ?? '';
    final result = await _manager.requestMessages(
      group ? chat.toBare() : _account,
      withJid: group ? null : chat.toBare(),
      end: cursor.isEmpty
          ? end?.toUtc().subtract(const Duration(milliseconds: 1))
          : null,
      rsmBefore: cursor,
      pageSize: _pageSize,
    );
    if (!isCurrent() || !result.isType<MamQueryResult>()) return null;
    final page = result.get<MamQueryResult>();
    return (count: page.count, complete: page.complete, first: page.first);
  }

  /// Count mode without a cursor walks backwards from the newest page.
  /// Otherwise walk forward from the saved id or the start of the day window.
  /// Always retain the newest id for resuming, even after a partial failure.
  Future<({int count, String? lastId})?> pageHistory(
    HistorySyncSetting setting, {
    required DateTime now,
    JID? room,
    DateTime? start,
    String? afterId,
  }) async {
    if (!isCurrent() || (room == null && !accountAvailable)) return null;
    final archive = room?.toBare() ?? _account;
    final limit = setting.mode == HistorySyncMode.count ? setting.count : null;
    String? lastId = afterId == null || afterId.isEmpty ? null : afterId;
    DateTime? pageStart;
    if (setting.mode == HistorySyncMode.days) {
      final window = Duration(days: setting.days);
      final raw = start?.toUtc();
      if (raw == null || raw.isAfter(now) || now.difference(raw) >= window) {
        lastId = null;
        pageStart = now.subtract(window);
      } else {
        pageStart = raw;
      }
    }
    final backwards = limit != null && lastId == null;
    var cursor = backwards ? '' : lastId;
    final seen = <String>{?cursor};
    var total = 0;
    var page = 0;
    var complete = false;
    var advanced = true;
    while (historySyncShouldContinue(
      mode: setting.mode,
      complete: complete,
      fetched: total,
      cursorAdvanced: advanced,
      messageLimit: limit,
    )) {
      final result = await _manager.requestMessages(
        archive,
        start: cursor == null ? pageStart : null,
        rsmBefore: backwards ? cursor : null,
        rsmAfter: backwards ? null : cursor,
        pageSize: limit == null ? _pageSize : min(_pageSize, limit - total),
      );
      if (!isCurrent()) return null;
      if (!result.isType<MamQueryResult>()) {
        _log.warning('MAM page $page failed for $archive');
        if (total == 0) return null;
        break;
      }
      final batch = result.get<MamQueryResult>();
      final next = backwards ? batch.first : batch.last;
      if (next != null && next.isNotEmpty && !seen.add(next)) {
        if (total == 0) return null;
        break;
      }
      // Without a resume point an incomplete response must not commit
      // the current time and skip the rest of the window on the next login.
      if (!backwards && !batch.complete && (next == null || next.isEmpty)) {
        if (total == 0) return null;
        break;
      }
      total += batch.count;
      if ((!backwards || lastId == null) && (batch.last?.isNotEmpty ?? false)) {
        lastId = batch.last;
      }
      complete = batch.complete;
      advanced = batch.count > 0 && next != null && next.isNotEmpty;
      cursor = next;
      _log.info(
        'MAM $archive page $page: ${batch.count} msg(s), complete=$complete',
      );
      page++;
    }
    return (count: total, lastId: lastId);
  }
}
