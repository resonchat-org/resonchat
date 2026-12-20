// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';

/// Never derive a user's identity by splitting a LiveKit identity on ':'.
/// Matrix server names may have ports or IPv6 literals.
Map<String, MatrixRtcCallMember> callRecipients(
  Iterable<MatrixRtcCallMember> members, {
  required String own,
  required String? directPeer,
  required bool Function(String user) allowed,
}) {
  final result = <String, MatrixRtcCallMember>{};
  for (final member in members) {
    final user = member.senderId;
    final device = member.deviceId;
    if (user == null ||
        device == null ||
        device.isEmpty ||
        (directPeer != null && user != directPeer) ||
        !allowed(user)) {
      continue;
    }
    final identity = '$user:$device';
    if (identity != own) result[identity] = member;
  }
  return result;
}
