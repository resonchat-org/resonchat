// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/config.dart';

/// Accept a local name or a full alias on the account's Matrix server.
mx.RoomAlias? localRoomAlias(String input, String server) {
  final value = input.trim();
  final alias = value.startsWith('#') ? value.substring(1) : value;
  final result = alias.contains(':')
      ? mx.RoomAlias('#$alias')
      : mx.RoomAlias.fromParts(alias, server);
  if (!result.isValid ||
      result.domain != server ||
      result.localpart.isEmpty ||
      result.localpart.contains(
        RegExp(r'[\s#\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]'),
      ) ||
      utf8.encode(result).length > 255) {
    return null;
  }
  return result;
}

bool isMatrixRoomAddress(String value) =>
    !value.contains(RegExp(r'\s')) &&
    value.indexOf(':') != 1 &&
    (mx.RoomId.tryParse(value) != null || mx.RoomAlias.tryParse(value) != null);

String matrixShareUri(String userId) =>
    'https://matrix.to/#/${Uri.encodeComponent(userId)}';

String matrixEventLink(String room, String event) =>
    '${matrixShareUri(room)}/${Uri.encodeComponent(event)}';

typedef MatrixLink = ({String address, String? event, List<String> via});

MatrixLink? parseMatrixLink(String raw) {
  const web = 'https://matrix.to/#/';
  final value = raw.trim();
  if (value.length > 8192) return null;
  final isWeb = value.startsWith(web);
  if (!isWeb && !value.startsWith('matrix:')) return null;
  try {
    final path = value.substring(isWeb ? web.length : 7).split('?');
    if (path.length > 2) return null;
    final parts = path.first.split('/').map(Uri.decodeComponent).toList();
    if (parts.any(
      (s) =>
          s.isEmpty ||
          s.contains(RegExp(r'[\s\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]')),
    )) {
      return null;
    }
    late String address;
    String? event;
    if (isWeb) {
      if (parts.length > 2) return null;
      address = parts.first;
      if (parts.length == 2) event = parts.last;
    } else {
      if (parts.length != 2 && parts.length != 4) return null;
      final sigil = switch (parts.first) {
        'u' || 'user' => '@',
        'r' || 'room' => '#',
        'roomid' => '!',
        _ => null,
      };
      if (sigil == null) return null;
      address = '$sigil${parts[1]}';
      if (parts.length == 4) {
        if (!const {'e', 'event'}.contains(parts[2])) return null;
        event = r'$' + parts[3];
      }
    }
    if (address.length < 2 ||
        !mx.MatrixIdExtension(address)
            .isValidMatrixIdStrict(strictDomainCheck: true)) {
      return null;
    }
    if (!isMatrixRoomAddress(address) &&
        (event != null || !MatrixConfig.validUserId(address))) {
      return null;
    }
    if (event != null &&
        (!event.startsWith(r'$') || event.length < 2 || event.contains('/'))) {
      return null;
    }
    final via = <String>[];
    if (path.length == 2) {
      final params = Uri(query: path.last).queryParametersAll;
      for (final host in params['via'] ?? const <String>[]) {
        if (via.length >= 10 ||
            !mx.MatrixIdExtension('@u:$host')
                .isValidMatrixIdStrict(strictDomainCheck: true)) {
          return null;
        }
        via.add(host);
      }
      if (params['action']?.any((a) => a != 'join' && a != 'chat') ?? false) {
        return null;
      }
    }
    return (address: address, event: event, via: via);
  } on ArgumentError {
    return null;
  } on FormatException {
    return null;
  }
}

/// Only prefill addresses. A QR code must never join a room by itself.
String? matrixScanAddress(String raw) {
  final value = raw.trim();
  if (MatrixConfig.validUserId(value) || isMatrixRoomAddress(value)) {
    return value;
  }
  final link = parseMatrixLink(value);
  return link?.event == null ? link?.address : null;
}
