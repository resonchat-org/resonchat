// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/persistence/account/matrix/matrix_store.dart';

class _Submission {
  _Submission(this.room, this.token, this.draft, this.accept, this.expected);
  final OutgoingJob? expected;
  final String room;
  final String token;
  final String? draft;
  final void Function()? accept;
  Uint8List? upload;
  bool committed = false;
}

class _Transaction {
  bool sawEcho = false;
}

/// Scope the SDK's synthetic sync to one send. Real syncs, history and
/// concurrent sends may use this database while that send waits for I/O.
class MatrixDatabase extends mx.MatrixSdkDatabase {
  MatrixDatabase(String name, this.store) : super(name, store);

  final DriftMatrixStore store;
  final _transactionKey = Object();
  _Submission? get _submission => Zone.current[this] as _Submission?;

  Future<T> submit<T>(
    String room,
    String token,
    Future<T> Function() send, {
    String? draft,
    OutgoingJob? expected,
    void Function()? onCommitted,
  }) => runZoned(
    send,
    zoneValues: {this: _Submission(room, token, draft, onCommitted, expected)},
  );

  @override
  Future<void> transaction(Future<void> Function() action) async {
    final submission = _submission;
    if (submission == null || submission.committed) {
      return super.transaction(action);
    }
    final parent = Zone.current[_transactionKey] as _Transaction?;
    final current = _Transaction();
    await super.transaction(() async {
      await runZoned(action, zoneValues: {_transactionKey: current});
      if (!current.sawEcho || parent != null || submission.committed) return;
      final room = submission.room;
      final token = submission.token;
      if (submission.draft case final draft?) {
        await store.db.draftsDao.clearSentDraft(room, draft);
      }
      if (submission.upload case final bytes?) {
        await store.keepUpload(room, token, bytes);
      }
      await store.db.outboxDao.handoff(
        room,
        token,
        expected: submission.expected,
      );
    });
    if (!current.sawEcho || submission.committed) return;
    if (parent != null) {
      parent.sawEcho = true;
    } else {
      submission.committed = true;
      submission.upload = null;
      submission.accept?.call();
    }
  }

  @override
  Future<void> storeEventUpdate(
    mx.RoomId roomId,
    mx.StrippedStateEvent event,
    mx.EventUpdateType type,
    mx.Client client,
  ) async {
    await super.storeEventUpdate(roomId, event, type, client);
    if (type != mx.EventUpdateType.timeline ||
        event is! mx.MatrixEvent ||
        event.senderId != client.userID) {
      return;
    }
    final token = event.unsigned?['transaction_id'];
    if (token is! String) return;
    if (event.eventId != token) return;
    final submission = _submission;
    if (submission == null ||
        submission.committed ||
        roomId != submission.room ||
        token != submission.token ||
        event.unsigned?[mx.messageSendingStatusKey] !=
            mx.EventStatus.sending.intValue) {
      return;
    }
    (Zone.current[_transactionKey] as _Transaction).sawEcho = true;
  }

  // The SDK's default retry cache is memory-only. Commit the original
  // alongside the first upload echo, keeping it out of reconnect replay.
  @override
  Future<void> storeFile(Uri mxcUri, Uint8List bytes, int time) async {
    final submission = _submission;
    if (submission != null && mxcUri == _file(submission.token)) {
      submission.upload = bytes;
      return;
    }
    await super.storeFile(mxcUri, bytes, time);
  }

  Uri _file(String token) => Uri(scheme: 'cache', host: 'file', path: token);

  @override
  Future<Uint8List?> getFile(Uri mxcUri) async {
    if (mxcUri.scheme == 'cache' &&
        mxcUri.host == 'file' &&
        mxcUri.pathSegments.isNotEmpty) {
      final bytes = await store.upload(mxcUri.pathSegments.join('/'));
      if (bytes != null) return bytes;
    }
    return super.getFile(mxcUri);
  }

  // The SDK removes the local event both on sync reconciliation and
  // when the user explicitly discards a failed send.
  @override
  Future<void> removeEvent(mx.EventId eventId, mx.RoomId roomId) async {
    await super.removeEvent(eventId, roomId);
    await store.forgetUpload(roomId, eventId);
  }

  @override
  Future<void> forgetRoom(mx.RoomId roomId) => transaction(() async {
    await super.forgetRoom(roomId);
    await store.forgetUpload(roomId);
    await store.db.outboxDao.clearOutbox(roomId);
    await store.db.translationsDao.clearChatTranslationChoice(roomId);
  });
}
