// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' as mx;
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/muc/muc.dart';

String describeInviteFailure(AppLocalizations l, InviteFailure failure) {
  final message = describeRoomError(l, failure.reason, l.inviteFailed);
  return message.startsWith(l.inviteFailed)
      ? message
      : '${l.inviteFailed}\n$message';
}

String describeRoomJoinError(AppLocalizations l, Object? error) =>
    describeRoomError(l, error, l.roomJoinFailed);

/// Keep the operation's fallback when there is no more specific reason.
/// Only display the protocol's explanation, never an exception or HTTP body.
String describeRoomError(AppLocalizations l, Object? error, String fallback) {
  final reason = switch (error) {
    BookmarkSyncFailed() => l.bookmarkSyncFailed,
    NoNicknameSpecified() => l.nicknameRequired,
    RoomNotJoinedError() => l.notConnectedTryAgain,
    MucServiceUnresponsive() => l.mucUnresponsive,
    TimeoutException() => l.requestTimedOut,
    http.ClientException() => l.serverUnreachable,
    MUCJoinError(:final condition) => switch (condition) {
      'conflict' => l.nicknameTaken,
      'not-authorized' => l.roomNeedsPassword,
      'forbidden' => l.bannedFromRoom,
      'not-allowed' => l.joinForbidden,
      'item-not-found' => l.roomNotFound,
      'registration-required' => l.roomMembersOnly,
      'not-acceptable' => l.roomNicknameReserved,
      'gone' || 'redirect' => l.roomGone,
      'resource-constraint' || 'service-unavailable' => l.roomFull,
      'remote-server-not-found' => l.serverUnreachable,
      'remote-server-timeout' => l.requestTimedOut,
      'jid-malformed' => l.invalidRoomAddress,
      _ => _withCode(fallback, condition),
    },
    MUCRequestException(:final condition) => switch (condition) {
      'forbidden' ||
      'not-allowed' ||
      'not-authorized' => l.roomPermissionDenied,
      'remote-server-timeout' => l.requestTimedOut,
      'remote-server-not-found' => l.serverUnreachable,
      _ => _withCode(fallback, condition),
    },
    mx.MatrixException(:final errcode, :final response) => switch (errcode) {
      'M_FORBIDDEN' || 'M_GUEST_ACCESS_FORBIDDEN' => l.roomPermissionDenied,
      'M_USER_BANNED' => l.bannedFromRoom,
      'M_NOT_FOUND' => l.roomUnavailable,
      'M_INCOMPATIBLE_ROOM_VERSION' ||
      'M_UNSUPPORTED_ROOM_VERSION' => l.roomVersionUnsupported,
      'M_UNABLE_TO_AUTHORISE_JOIN' ||
      'M_UNABLE_TO_GRANT_JOIN' => l.roomJoinAuthorizationFailed,
      'M_LIMIT_EXCEEDED' => l.requestRateLimited,
      'M_ROOM_IN_USE' => l.roomAddressTaken,
      'M_INVALID_ROOM_STATE' || 'M_BAD_STATE' => l.roomStateChanged,
      _ => switch (response?.statusCode) {
        403 => l.roomPermissionDenied,
        404 => l.roomUnavailable,
        429 => l.requestRateLimited,
        _ => _withCode(fallback, errcode),
      },
    },
    _ => fallback,
  };
  final detail = switch (error) {
    MUCRequestException(:final text) => text,
    mx.MatrixException(raw: {'error': final String text}) => text,
    _ => null,
  };
  if (detail == null) return reason;
  final clean = detail
      .replaceAll(
        RegExp(r'[\s\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]+'),
        ' ',
      )
      .trim();
  if (clean.isEmpty || clean == reason) return reason;
  final runes = clean.runes.take(201).toList();
  final message = runes.length <= 200
      ? clean
      : '${String.fromCharCodes(runes.take(200))}…';
  return '$reason\n${l.serverExplanation(message)}';
}

String _withCode(String fallback, String? code) =>
    code != null &&
        code != 'M_UNKNOWN' &&
        RegExp(r'^(M_[A-Z0-9_]{1,64}|[a-z-]{1,64})$').hasMatch(code)
    ? '$fallback ($code)'
    : fallback;
