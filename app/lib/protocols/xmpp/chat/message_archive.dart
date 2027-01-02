// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' show min;

import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/messaging/timeline.dart' show HistoryPage;
import 'package:resonchat/protocols/xmpp/chat/archive_batch.dart';
import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';
import 'package:resonchat/protocols/xmpp/connection/reconnect_backoff.dart'
    show connectTimeout;

final _log = Logger('MessageArchive');

/// A contiguous prefix may have a safe RSM cursor even when it did not reach
/// the latest message. In that case never replace the fallback time with now.
typedef ArchiveProgress = ({int count, String? lastId, bool throughNow});

typedef _PendingPage = ({
  (HistorySyncMode, int) window,
  DateTime started,
  String? cursor,
  String? lastId,
  DateTime? start,
  int total,
  bool backwards,
  Set<String> seen,
});

/// A service replaces its MAM manager on reconnect. Keep only page positions,
/// never the old query id, result callbacks or partially written page.
class ArchiveRecovery {
  final _pending = <(JID, JID), _PendingPage>{};
  Completer<MessageArchive?> _next = Completer();

  /// Manual history requests have no login bootstrap to restart them.
  void streamReady(MessageArchive? archive) {
    final waiting = _next;
    _next = Completer();
    waiting.complete(archive);
  }

  void clear() {
    _pending.clear();
    streamReady(null);
  }
}

/// MAM queries for one connection. Results enter the normal inbound pipeline.
class MessageArchive {
  MessageArchive(
    this._manager,
    JID account, {
    required this.accountAvailable,
    required this.isCurrent,
    this.recovery,
    this.onResult,
    this.onReceipts,
  }) : _account = account.toBare();

  final MessageArchiveManagementManager _manager;
  final JID _account;
  final bool accountAvailable;
  final bool Function() isCurrent;
  final ArchiveRecovery? recovery;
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
    final replacement = recovery?._next.future;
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
    if (!isCurrent() && replacement != null) {
      // Bound the foreground wait if the device stays offline. Only a new
      // stream can retry; a normal server error must not spin.
      final next = await replacement.timeout(
        connectTimeout,
        onTimeout: () => null,
      );
      if (next == null || next._account != _account) return null;
      return next.fetchOlderHistory(
        chat,
        group: group,
        end: end,
        beforeId: beforeId,
      );
    }
    if (page == null) return null;
    return (count: page.count, complete: page.complete, first: page.first);
  }

  /// Count mode without a cursor walks backwards from the newest page.
  /// Otherwise walk forward from the saved id or the start of the day window.
  /// Only forward paging can persist a partial cursor. Backwards pulls must
  /// close the older gap before advancing the newest id.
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
    // Login (or a confirmed room rejoin) starts one pull per archive.
    // Continue at the interrupted page, not at the end of its partial data.
    final key = (_account, archive);
    final window = (setting.mode, limit ?? setting.days);
    final pending = recovery?._pending.remove(key);
    final retry =
        pending != null &&
            pending.window == window &&
            (limit != null ||
                now.difference(pending.started) < Duration(days: setting.days))
        ? pending
        : null;
    final backwards = retry?.backwards ?? (limit != null && lastId == null);
    var cursor = backwards ? '' : lastId;
    if (retry != null) {
      cursor = retry.cursor;
      lastId = retry.lastId;
      pageStart = retry.start;
    }
    final seen = retry?.seen ?? <String>{?cursor};
    var total = retry?.total ?? 0;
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
      recovery?._pending[key] = (
        window: window,
        started: retry?.started ?? now,
        seen: seen,
        cursor: cursor,
        lastId: lastId,
        start: pageStart,
        total: total,
        backwards: backwards,
      );
      final batch = await _page(
        run,
        archive,
        start: cursor == null ? pageStart : null,
        rsmBefore: backwards ? cursor : null,
        rsmAfter: backwards ? null : cursor,
        pageSize: limit == null ? _pageSize : min(_pageSize, limit - total),
      );
      if (!isCurrent()) return null;
      recovery?._pending.remove(key);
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
    if (backwards && retry != null && retry.total > 0 && lastId != null) {
      // The newest page predates this login. Once the old gap is closed,
      // pick up messages that arrived offline before advancing the timestamp.
      final newer = await _pull(
        run,
        setting,
        now: now,
        room: room,
        afterId: lastId,
      );
      if (newer == null) return null;
      return (
        count: total + newer.count,
        lastId: newer.lastId,
        throughNow: newer.throughNow,
      );
    }
    return (count: total, lastId: lastId, throughNow: complete || backwards);
  }
}
