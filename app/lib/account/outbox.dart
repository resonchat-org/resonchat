// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:logging/logging.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/message_schedule.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/domain/messaging/batch_pacer.dart';
import 'package:resonchat/domain/messaging/message_send_status.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/locale_controller.dart';
import 'package:resonchat/persistence/auto_reply.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/muc/private_message.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// Result of one queue entry, separated so a failed or detached row is never
/// reported as a successful send.
enum _QueueOutcome {
  /// The protocol accepted the send from this queue entry.
  sent,

  /// A terminal local row now owns the visible result and retry payload.
  detached,

  /// Leave the queue entry and payload untouched; do not replay.
  keep,
}

/// Holds deferred sends until the protocol takes ownership of a local echo.
///
/// Stable transaction IDs let a retry reuse the same identifier after a crash.
class Outbox {
  Outbox(this.session, this.db, {DateTime Function()? now}) {
    schedule = MessageSchedule(db, _send, _newId, now: now);
  }
  final AccountSession session;
  final AppDatabase db;
  final _lock = Lock();
  bool _closed = false, _online = false;
  bool get online {
    final s = session;
    return !_closed &&
        s.status == ConnectionStatus.connected &&
        (s is! XmppSession || s.outboxReady);
  }

  late final MessageSchedule schedule;
  final _replies = AutoReplyEngine(loadAutoReply);

  void close() {
    _closed = true;
    schedule.close();
  }

  void update() {
    final now = online;
    if (now && !_online) {
      unawaited(drain());
      unawaited(schedule.refresh());
    }
    _online = now;
  }

  static String key(String id) => 'outbox:$id';
  static List<Map<String, dynamic>> decode(String? data) {
    if (data == null) return [];
    final items = jsonDecode(data);
    if (items is! List) throw const FormatException('Invalid outbox');
    final ids = <String>{};
    for (final item in items) {
      if (item is! Map<String, dynamic> ||
          item['id'] is! String ||
          item['id'] == '' ||
          !ids.add(item['id']) ||
          item['text'] is! String) {
        throw const FormatException('Invalid outbox entry');
      }
    }
    return items.cast<Map<String, dynamic>>();
  }

  // Live replies and timed messages use the same transport as queued text.
  // Only ordinary offline sends enter the reconnect queue.
  Future<void> onMessage({
    required String conversationId,
    required String? eventId,
    required String body,
    String thread = '',
    String parent = '',
    String? directPeer,
  }) => _replies.handle(
    conversationId: conversationId,
    eventId: eventId,
    body: body,
    send: (text) async {
      if (!online) return;
      final (entry, _) = await _entry(
        conversationId,
        text,
        (localeFromPref(await appPrefs.getString(prefLocaleKey)) ??
                resolveAppLocale(PlatformDispatcher.instance.locale))
            .languageCode,
        thread: thread,
        parent: parent,
      );
      entry['notice'] = true;
      if (directPeer != null) entry['peer'] = directPeer;
      await _send(conversationId, entry, null);
    },
  );

  /// Schedules [text] for [at] with the current conversation settings.
  ///
  /// Returns false if a required plaintext confirmation is unavailable or
  /// declined.
  Future<bool> scheduleText(
    String id,
    String text,
    DateTime at,
    AppLocalizations l, {
    ScheduledMessage? replacing,
    ScheduleRepeat repeat = ScheduleRepeat.once,
    ChatTrackConfirm? confirm,
  }) async {
    final (entry, plaintextOnly) = await _entry(id, text, l.localeName);
    if (session is XmppSession &&
        !plaintextOnly &&
        entry['track'] == Track.none.stored &&
        !await db.plaintextAcknowledged(id)) {
      if (confirm == null ||
          !await confirm.confirmPlaintext(
            contact: id,
            alternative: Track.omemo,
          )) {
        return false;
      }
      await db.acknowledgePlaintext(id);
    }
    final account = session;
    if (account is MatrixSession) {
      final peer = account.room(id)?.directChatMatrixID;
      if (peer != null) entry['peer'] = peer;
    }
    await schedule.save(id, entry, at, replacing: replacing, repeat: repeat);
    return true;
  }

  /// Stores a deferred send for conversation [id] in one transaction.
  ///
  /// For an attachment, [text] holds the file name and [bytes] are stored
  /// separately under the same queue token.
  Future<void> enqueue(
    String id,
    String text,
    AppLocalizations l, {
    ChatReplyTarget? reply,
    String? submittedDraft,
    String thread = '',
    String parent = '',
    RoomRecipient? pm,
    List<int>? bytes,
    String? mime,
    OutgoingSticker? sticker,
  }) async {
    final (entry, _) = await _entry(
      id,
      text,
      l.localeName,
      reply: reply,
      thread: thread,
      parent: parent,
      pm: pm,
    );
    if (sticker != null) {
      bytes = sticker.bytes;
      entry['sticker'] = sticker.toJson();
    }
    if (bytes != null) {
      entry['file'] = true;
      entry['mime'] = mime;
    }
    await db.transaction(() async {
      if (bytes != null) {
        await db.storeQueuedFile(id, entry['id'], Uint8List.fromList(bytes));
      }
      final entries = decode(await db.metaValue(key(id)))..add(entry);
      await db.setMetaValue(key(id), jsonEncode(entries));
      if (submittedDraft != null) {
        final route = entry['mucRoute'] as String?;
        await db.clearSentDraft(
          id,
          submittedDraft,
          route: route == publicRoomRoute ? null : route,
        );
      }
    });
    if (online) unawaited(drain(only: id));
  }

  String _newId() {
    final s = session;
    return s is XmppSession
        ? s.xmpp.allocateStanzaId()
        : (s as MatrixSession).client.generateUniqueTransactionId();
  }

  Future<(Map<String, dynamic>, bool)> _entry(
    String id,
    String text,
    String language, {
    ChatReplyTarget? reply,
    String thread = '',
    String parent = '',
    RoomRecipient? pm,
  }) async {
    if (_closed) throw StateError('Outbox is closed');
    final s = session;
    final chat = await db.getChat(id);
    final group = chat?.isGroup == true;
    final plaintextOnly = group && chat?.mucPrivateNonAnonymous != true;
    final track = s is XmppSession
        ? (plaintextOnly
              ? Track.none
              : await db.trackOverride(id) ?? await appPrefs.globalTrack())
        : null;
    String? route;
    if (s is XmppSession && (group || pm != null)) {
      final recipient = await resolveRoomRecipient(
        db,
        id,
        group: group,
        selected: pm,
        replyId: reply?.id,
      );
      if (recipient != null) {
        if (track != Track.none) throw RoomSendFailure.encryption;
        if (online &&
            await s.xmpp.membership.privateRecipient(id, recipient.nick) !=
                recipient) {
          throw RoomSendFailure.recipient;
        }
      }
      route = recipient?.encode() ?? publicRoomRoute;
    }
    return (
      <String, dynamic>{
        'id': _newId(),
        'text': text,
        'lang': language,
        'thread': thread,
        'parent': parent,
        if (reply != null) 'reply': [reply.id, reply.author, reply.body],
        if (track != null) 'track': track.stored,
        'group': group,
        'mucRoute': ?route,
        if (s is MatrixSession) 'encrypted': s.room(id)?.encrypted != false,
      },
      plaintextOnly,
    );
  }

  /// Deletes the queued item identified by [token] and its stored attachment.
  Future<void> remove(String id, String token) =>
      db.removeOutboxEntry(id, token);

  final _replay = BatchPacer();

  /// Retries queued sends in order, optionally restricted to conversation
  /// [only].
  ///
  /// Concurrent drains run serially. A refused send pauses its conversation
  /// while other conversations can continue. Going offline stops the drain.
  ///
  /// An entry with a local outgoing row is never replayed. A confirmed or
  /// visibly failed row takes ownership and the entry is detached; a row that
  /// is still `waiting` or handed-but-unconfirmed keeps both the entry and its
  /// stored payload until ownership is released.
  Future<void> drain({
    ChatTrackConfirm? confirm,
    String? only,
    void Function(RoomSendFailure)? onRoomFailure,
  }) => _lock.synchronized(() async {
    if (!online) return;
    try {
      final records = only == null
          ? await db.metaEntriesWithPrefix('outbox:')
          : [
              if (await db.metaValue(key(only)) case final value?)
                MetaData(key: key(only), value: value),
            ];
      for (final record in records) {
        final id = record.key.substring('outbox:'.length);
        try {
          for (final item in decode(record.value)) {
            if (!online) return;
            await _replay.beforeNext();
            if (!online) return;
            // Recheck cancellation after waiting for the send slot.
            final token = item['id'] as String;
            if (!decode(await db.metaValue(record.key))
                .any((e) => e['id'] == token)) {
              continue;
            }
            if (await _deliver(id, item, confirm) == _QueueOutcome.keep) break;
            await remove(id, token);
          }
        } on RoomSendFailure catch (failure) {
          onRoomFailure?.call(failure);
        } catch (e, st) {
          if (!_closed) {
            Logger('Outbox').warning('Deferred send needs attention', e, st);
          }
        }
      }
    } catch (e, st) {
      if (!_closed) Logger('Outbox').warning('Cannot drain outbox', e, st);
    }
  });

  /// Boolean adapter for scheduled sends and live replies.
  Future<bool> _send(
    String id,
    Map<String, dynamic> item,
    ChatTrackConfirm? confirm,
  ) async => await _deliver(id, item, confirm) != _QueueOutcome.keep;

  Future<_QueueOutcome> _deliver(
    String id,
    Map<String, dynamic> item,
    ChatTrackConfirm? confirm,
  ) async {
    if (!online) return _QueueOutcome.keep;
    final notice = item['notice'] == true;
    final token = item['id'] as String;
    final s = session;
    final MessagingService service;
    if (s is XmppSession) {
      // A durable outgoing row means this task may already have been handed to
      // the stream. Never replay it here: the row either already has a terminal
      // result or its live send still owns the outcome.
      final row = await db.messageWithStanzaId(id, token);
      if (row != null && !row.incoming) {
        return _localRowOutcome(row, item);
      }
      final chat = await db.getChat(id);
      final track = Track.fromStored(item['track']);
      if (chat == null ||
          track == null ||
          chat.isGroup != item['group'] ||
          (notice && chat.isGroup) ||
          s.xmpp.blockedJids.contains(id)) {
        return _QueueOutcome.keep;
      }
      final plaintextOnly = chat.isGroup && !chat.mucPrivateNonAnonymous;
      final route = item['mucRoute'];
      final reply = item['reply'];
      // Pre-upgrade PM jobs only retained a nickname. They may never be
      // replayed to whoever happens to occupy that name after a reconnect.
      if (item.containsKey('pm') ||
          (route != null &&
              (route is! String || route.isEmpty || !chat.isGroup)) ||
          (chat.isGroup &&
              route == null &&
              (reply != null || item['file'] == true))) {
        throw RoomSendFailure.recipient;
      }
      final pinned = route is String ? decodeRecipient(id, route) : null;
      if (chat.isGroup) {
        final resolved = await resolveRoomRecipient(
          db,
          id,
          group: true,
          selected: pinned,
          replyId: reply == null ? null : reply[0] as String,
        );
        if (resolved != pinned) throw RoomSendFailure.recipient;
      }
      if (pinned != null) {
        if (track != Track.none ||
            (!plaintextOnly &&
                (await db.trackOverride(id) ?? await appPrefs.globalTrack()) !=
                    Track.none)) {
          throw RoomSendFailure.encryption;
        }
        if (await s.xmpp.membership.privateRecipient(id, pinned.nick) !=
            pinned) {
          throw RoomSendFailure.recipient;
        }
      }
      if ((plaintextOnly && track != Track.none) ||
          (chat.isGroup && chat.mucNick.isEmpty)) {
        return _QueueOutcome.keep;
      }
      if (item['at'] != null &&
          track == Track.none &&
          !plaintextOnly &&
          (await db.trackOverride(id) ?? await appPrefs.globalTrack()) !=
              Track.none) {
        return _QueueOutcome.keep;
      }
      if (track == Track.none &&
          !plaintextOnly &&
          confirm == null &&
          !await db.plaintextAcknowledged(id)) {
        return _QueueOutcome.keep;
      }
      service = s.messaging(
        id,
        options: XmppSendOptions(
          originId: token,
          autoReply: notice,
          pinnedTrack: track,
          isGroup: chat.isGroup,
          mucEncryptable: chat.mucPrivateNonAnonymous,
          privateRecipient: pinned,
          isDisposed: () => _closed,
          confirm:
              confirm ??
              ChatTrackConfirm(
                confirmPlaintext: ({
                  required contact,
                  required alternative,
                }) async => false,
              ),
        ),
      );
    } else if (s is MatrixSession) {
      final room = s.room(id);
      if (room == null ||
          room.membership != mx.Membership.join ||
          room.isSpace ||
          (notice && item['peer'] is! String) ||
          (item['peer'] != null && !isMatrixDirectPeer(room, item['peer'])) ||
          (item['encrypted'] == true && !room.encrypted) ||
          s.blocks.contains(room.directChatMatrixID)) {
        return _QueueOutcome.keep;
      }
      final matrix = MatrixMessaging(
        s,
        id,
        transactionId: token,
        autoReply: notice,
      );
      if (await matrix.hasLocalEcho(token)) return _QueueOutcome.detached;
      service = matrix;
    } else {
      return _QueueOutcome.keep;
    }
    if (!online) return _QueueOutcome.keep;
    final l = lookupAppLocalizations(
      localeFromPref(item['lang']) ??
          resolveAppLocale(PlatformDispatcher.instance.locale),
    );
    final text = item['text'] as String;
    final r = item['reply'] as List?;
    if (item['file'] == true) {
      final bytes = await db.queuedFile(id, token);
      if (bytes == null || !online) return _QueueOutcome.keep;
      final sticker = item['sticker'];
      final result = sticker is Map
          ? await service.sendSticker(
              OutgoingSticker.fromJson(sticker, bytes),
              threadId: item['thread'],
              threadParent: item['parent'] ?? '',
              l10n: l,
            )
          : await service.sendAttachmentBytes(
              bytes,
              fileName: text,
              mimeOverride: item['mime'],
              threadId: item['thread'],
              threadParent: item['parent'] ?? '',
              l10n: l,
              progress: (_, _, _) {},
            );
      return _resultOutcome(
        id: id,
        token: token,
        item: item,
        sent: result.sent,
        queued: result.queued,
      );
    }
    final result = await service.sendText(
      text,
      l10n: l,
      onQueued: () {},
      threadId: item['thread'],
      threadParent: item['parent'],
      reply: r == null
          ? null
          : (id: r[0] as String, author: r[1] as String, body: r[2] as String),
    );
    return _resultOutcome(
      id: id,
      token: token,
      item: item,
      sent: result.sent,
      queued: result.queued,
    );
  }

  /// A failure that reports a local echo may detach only when that durable row
  /// exists and owns a terminal result. A bare `queued: true` must not drop
  /// the queue entry after the row has vanished.
  Future<_QueueOutcome> _resultOutcome({
    required String id,
    required String token,
    required Map<String, dynamic> item,
    required bool sent,
    required bool queued,
  }) async {
    if (sent) return _QueueOutcome.sent;
    if (!queued) return _QueueOutcome.keep;
    if (session is! XmppSession) return _QueueOutcome.detached;
    final row = await db.messageWithStanzaId(id, token);
    if (row == null || row.incoming) return _QueueOutcome.keep;
    return _localRowOutcome(row, item);
  }

  /// Classifies an existing local row without ever replaying it.
  _QueueOutcome _localRowOutcome(Message row, Map<String, dynamic> item) {
    final status = row.sendStatus;
    if (status == MessageSendStatus.send ||
        status == MessageSendStatus.sendReceived ||
        status == MessageSendStatus.sendDisplayed) {
      return _QueueOutcome.detached;
    }
    if (status == MessageSendStatus.sendFailed) {
      return _rowOwnsRetry(row, item)
          ? _QueueOutcome.detached
          : _QueueOutcome.keep;
    }
    // `waiting` has not been handed off; `unsend` may still be on the wire.
    // Without a released terminal result the queue must neither replay it nor
    // discard its payload.
    return _QueueOutcome.keep;
  }

  /// Whether a failed row can own retry after the queue entry is detached.
  ///
  /// Detaching deletes any queued attachment. The row must therefore still
  /// carry a retryable payload (uploaded or local bytes, and local bytes for a
  /// sticker shape) and the exact room/private route; otherwise the queued
  /// entry and payload are kept instead.
  bool _rowOwnsRetry(Message row, Map<String, dynamic> item) {
    if (item['file'] == true && row.localPath.isEmpty && row.mediaUrl.isEmpty) {
      return false;
    }
    final sticker = item['sticker'];
    if (sticker is Map && sticker['asImage'] != true && row.localPath.isEmpty) {
      return false;
    }
    final route = item['mucRoute'];
    if (item['group'] == true || route != null) {
      if (route is! String || row.mucRoute != route) return false;
    } else if (row.mucRoute.isNotEmpty) {
      return false;
    }
    return true;
  }
}
