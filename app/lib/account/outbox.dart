// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:logging/logging.dart';
import 'package:synchronized/synchronized.dart';

import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/matrix/messaging.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/session.dart';

/// The account database owns queued sends until the protocol has a local echo.
/// Stable transaction ids also cover a crash during that hand-off.
class Outbox {
  Outbox(this.session, this.db);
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

  void close() => _closed = true;
  void update() {
    final now = online;
    if (now && !_online) unawaited(drain());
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

  Future<void> enqueue(
    String id,
    String text,
    AppLocalizations l, {
    ChatReplyTarget? reply,
    String thread = '',
    String parent = '',
    String? pm,
    List<int>? bytes,
    String? mime,
  }) async {
    if (_closed) throw StateError('Outbox is closed');
    final s = session;
    final chat = await db.getChat(id);
    final group = chat?.isGroup == true;
    final track = s is XmppSession
        ? (group && chat?.mucPrivateNonAnonymous != true || pm != null
              ? Track.none
              : await db.trackOverride(id) ?? await appPrefs.globalTrack())
        : null;
    final entry = <String, dynamic>{
      'id': s is XmppSession
          ? s.xmpp.allocateStanzaId()
          : (s as MatrixSession).client.generateUniqueTransactionId(),
      'text': text,
      'lang': l.localeName,
      'thread': thread,
      'parent': parent,
      if (reply != null) 'reply': [reply.id, reply.author, reply.body],
      if (bytes != null) 'file': true,
      'mime': ?mime,
      if (track != null) 'track': track.stored,
      'group': group,
      'pm': ?pm,
      if (s is MatrixSession) 'encrypted': s.room(id)?.encrypted != false,
    };
    await db.transaction(() async {
      if (bytes != null) {
        await db.storeQueuedFile(id, entry['id'], Uint8List.fromList(bytes));
      }
      final entries = decode(await db.metaValue(key(id)))..add(entry);
      await db.setMetaValue(key(id), jsonEncode(entries));
    });
    if (online) unawaited(drain());
  }

  Future<void> remove(String id, String token) => db.transaction(() async {
    final entries = decode(await db.metaValue(key(id)));
    final index = entries.indexWhere((m) => m['id'] == token);
    if (index == -1) return;
    final removed = entries.removeAt(index);
    if (removed['file'] == true) await db.removeQueuedFile(id, token);
    if (entries.isEmpty) {
      await db.deleteMetaValue(key(id));
    } else {
      await db.setMetaValue(key(id), jsonEncode(entries));
    }
  });

  Future<void> drain({ChatTrackConfirm? confirm, String? only}) =>
      _lock.synchronized(() async {
        if (!online) return;
        try {
          for (final record in await db.metaEntriesWithPrefix('outbox:')) {
            final id = record.key.substring('outbox:'.length);
            if (only != null && only != id) continue;
            try {
              for (final item in decode(record.value)) {
                if (!online) return;
                final token = item['id'] as String;
                if (!decode(await db.metaValue(record.key))
                    .any((e) => e['id'] == token)) {
                  continue;
                }
                if (!await _send(id, item, confirm)) break;
                await remove(id, token);
              }
            } catch (e, st) {
              if (!_closed) {
                Logger('Outbox')
                    .warning('Deferred send needs attention', e, st);
              }
            }
          }
        } catch (e, st) {
          if (!_closed) Logger('Outbox').warning('Cannot drain outbox', e, st);
        }
      });

  Future<bool> _send(
    String id,
    Map<String, dynamic> item,
    ChatTrackConfirm? confirm,
  ) async {
    final token = item['id'] as String;
    final s = session;
    final MessagingService service;
    if (s is XmppSession) {
      if ((await db.messageWithStanzaId(id, token))?.incoming == false) {
        return true;
      }
      final chat = await db.getChat(id);
      final track = Track.fromStored(item['track']);
      if (chat == null ||
          track == null ||
          chat.isGroup != item['group'] ||
          s.xmpp.blockedJids.contains(id)) {
        return false;
      }
      if (chat.isGroup &&
          (!chat.mucPrivateNonAnonymous && track != Track.none ||
              chat.mucNick.isEmpty)) {
        return false;
      }
      if (track == Track.none &&
          confirm == null &&
          !await db.plaintextAcknowledged(id)) {
        return false;
      }
      service = s.messaging(
        id,
        options: XmppSendOptions(
          originId: token,
          pinnedTrack: track,
          isGroup: chat.isGroup,
          mucEncryptable: chat.mucPrivateNonAnonymous,
          mucPmNick: item['pm'],
          isDisposed: () => _closed,
          confirm:
              confirm ??
              ChatTrackConfirm(
                confirmPlaintext: ({
                  required contact,
                  required alternative,
                }) async => false,
                askTrackSubstitute: ({
                  required blocked,
                  required alternative,
                }) async => null,
              ),
        ),
      );
    } else if (s is MatrixSession) {
      final room = s.room(id);
      if (room == null ||
          (item['encrypted'] == true && !room.encrypted) ||
          s.blocks.contains(room.directChatMatrixID)) {
        return false;
      }
      final matrix = MatrixMessaging(s, id, transactionId: token);
      if (await matrix.hasLocalEcho(token)) return true;
      service = matrix;
    } else {
      return false;
    }
    if (!online) return false;
    final l = lookupAppLocalizations(Locale(item['lang']));
    final text = item['text'] as String;
    final r = item['reply'] as List?;
    if (item['file'] == true) {
      final bytes = await db.queuedFile(id, token);
      if (bytes == null || !online) return false;
      final result = await service.sendAttachmentBytes(
        bytes,
        fileName: text,
        mimeOverride: item['mime'],
        threadId: item['thread'],
        l10n: l,
        progress: (_, _, _) {},
      );
      return result.sent || result.queued;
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
    return result.sent || result.queued;
  }
}
