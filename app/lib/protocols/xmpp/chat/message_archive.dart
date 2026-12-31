// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' show min;

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/timeline.dart' show HistoryPage;
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';

final _log = Logger('MessageArchive');

/// A contiguous prefix may have a safe RSM cursor even when it did not reach
/// the latest message. In that case never replace the fallback time with now.
typedef ArchiveProgress = ({int count, String? lastId, bool throughNow});

/// MAM queries for one connection. Results enter the normal inbound pipeline.
class MessageArchive {
  MessageArchive(
    this._manager,
    JID account, {
    required this.accountAvailable,
    required this.isCurrent,
    this.onResult,
    this.onReceipts,
  }) : _account = account.toBare();

  final MessageArchiveManagementManager _manager;
  final JID _account;
  final bool accountAvailable;
  final bool Function() isCurrent;
  final Future<void> Function(XmppEvent event, ArchiveBatch batch)? onResult;
  final void Function(ArchiveBatch batch)? onReceipts;
  static const int _pageSize = 50;

  // The stanza queue must remain free to deliver fin (and any IQ responses
  // needed during storage). Wait for each page's writes *outside* the queue.
  Future<MamQueryResult?> _page(
    ArchiveBatch batch,
    JID archive, {
    JID? withJid,
    DateTime? start,
    DateTime? end,
    String? rsmAfter,
    String? rsmBefore,
    required int pageSize,
  }) async {
    final writes = <Future<void>>[];
    var failed = false;
    Future<void> apply(XmppEvent event) async {
      if (!isCurrent()) return;
      try {
        await onResult!(event, batch);
      } catch (error) {
        failed = true;
        _log.warning('MAM write failed: ${error.runtimeType}');
      }
    }

    MamQueryResult? page;
    try {
      final result = await _manager.requestMessages(
        archive,
        withJid: withJid,
        start: start,
        end: end,
        rsmAfter: rsmAfter,
        rsmBefore: rsmBefore,
        pageSize: pageSize,
        onResult: onResult == null ? null : (event) => writes.add(apply(event)),
      );
      if (result.isType<MamQueryResult>()) page = result.get<MamQueryResult>();
    } catch (error) {
      _log.warning('MAM request failed: ${error.runtimeType}');
    }
    await Future.wait(writes);
    return failed || !isCurrent() ? null : page;
  }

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
    final page = await _page(
      ArchiveBatch(ArchivePurpose.history),
      group ? chat.toBare() : _account,
      withJid: group ? null : chat.toBare(),
      end: cursor.isEmpty
          ? end?.toUtc().subtract(const Duration(milliseconds: 1))
          : null,
      rsmBefore: cursor,
      pageSize: _pageSize,
    );
    if (page == null) return null;
    return (count: page.count, complete: page.complete, first: page.first);
  }

  /// Count mode without a cursor walks backwards from the newest page.
  /// Otherwise walk forward from the saved id or the start of the day window.
  /// Only forward paging can resume from an earlier successful page. A failed
  /// backwards pull must retry from the newest page so no older gap is lost.
  Future<ArchiveProgress?> pageHistory(
    HistorySyncSetting setting, {
    required DateTime now,
    JID? room,
    DateTime? start,
    String? afterId,
  }) async {
    if (!isCurrent() || (room == null && !accountAvailable)) return null;
    final run = ArchiveBatch(
      room == null ? ArchivePurpose.accountCatchUp : ArchivePurpose.roomCatchUp,
    );
    try {
      return await _pull(
        run,
        setting,
        now: now,
        room: room,
        start: start,
        afterId: afterId,
      );
    } finally {
      // A failed page may still have committed rows. Replays are silent, so
      // finish those alerts once even if a later page failed.
      if (isCurrent()) {
        onReceipts?.call(run);
        await run.finish(isCurrent);
      }
    }
  }

  Future<ArchiveProgress?> _pull(
    ArchiveBatch run,
    HistorySyncSetting setting, {
    required DateTime now,
    JID? room,
    DateTime? start,
    String? afterId,
  }) async {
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
      final batch = await _page(
        run,
        archive,
        start: cursor == null ? pageStart : null,
        rsmBefore: backwards ? cursor : null,
        rsmAfter: backwards ? null : cursor,
        pageSize: limit == null ? _pageSize : min(_pageSize, limit - total),
      );
      if (!isCurrent()) return null;
      if (batch == null) {
        _log.warning('MAM page $page failed for $archive');
        if (total == 0 || backwards) return null;
        break;
      }
      final next = backwards ? batch.first : batch.last;
      if (next != null && next.isNotEmpty && !seen.add(next)) {
        if (total == 0 || backwards) return null;
        break;
      }
      // Without a resume point an incomplete response must not commit
      // the current time and skip the rest of the window on the next login.
      if (!batch.complete && (next == null || next.isEmpty)) {
        if (total == 0 || backwards) return null;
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
    return (count: total, lastId: lastId, throughNow: complete || backwards);
  }
}
