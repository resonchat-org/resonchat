// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:moxxmpp/moxxmpp.dart';

/// Try a bounded number of devices because XEP-0202 support varies by client.
Future<Duration?> queryContactOffset(
  String bare,
  Iterable<String> resources,
  Future<XMLNode?> Function(StanzaDetails) send, {
  required bool Function() active,
}) async {
  final targets = resources.take(3).toList();
  if (targets.isEmpty) targets.add(bare);
  for (final target in targets) {
    if (!active()) break;
    final XMLNode? result;
    try {
      result = await send(entityTimeRequest(target))
          .timeout(const Duration(seconds: 3));
    } on TimeoutException {
      continue;
    }
    final offset = entityTimeOffset(result);
    if (!active()) break;
    if (offset != null) return offset;
  }
  return null;
}
