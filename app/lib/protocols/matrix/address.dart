// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/config.dart';

bool isMatrixRoomAddress(String value) =>
    !value.contains(RegExp(r'\s')) &&
    value.indexOf(':') != 1 &&
    (mx.RoomId.tryParse(value) != null || mx.RoomAlias.tryParse(value) != null);

String matrixShareUri(String userId) =>
    'https://matrix.to/#/${Uri.encodeComponent(userId)}';

/// Only prefill addresses. A QR code must never join a room by itself.
String? matrixScanAddress(String raw) {
  final value = raw.trim();
  if (MatrixConfig.validUserId(value) || isMatrixRoomAddress(value)) {
    return value;
  }
  if (!value.startsWith('https://matrix.to/#/') &&
      !value.startsWith('matrix:')) {
    return null;
  }
  try {
    final parts = mx.MatrixIdExtension(value).parseIdentifierIntoParts();
    if (parts == null || parts.secondaryIdentifier != null) return null;
    final address = parts.primaryIdentifier;
    return MatrixConfig.validUserId(address) || isMatrixRoomAddress(address)
        ? address
        : null;
  } on FormatException {
    return null;
  }
}
