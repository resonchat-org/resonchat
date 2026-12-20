// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:moxxmpp/moxxmpp.dart';

const entityTimeNamespace = 'urn:xmpp:time';

String formatOffset(Duration zone) {
  final minutes = zone.inMinutes.abs();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${zone.isNegative ? '-' : '+'}${two(minutes ~/ 60)}:${two(minutes % 60)}';
}

Duration? parseOffset(String? raw) {
  if (raw == 'Z') return Duration.zero;
  if (raw == null || !RegExp(r'^[+-]\d\d:[0-5]\d$').hasMatch(raw)) return null;
  final minutes =
      int.parse(raw.substring(1, 3)) * 60 + int.parse(raw.substring(4));
  if (minutes > 840) return null;
  return Duration(minutes: raw.startsWith('-') ? -minutes : minutes);
}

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
      result = await send(
        StanzaDetails(
          Stanza.iq(
            to: target,
            type: 'get',
            children: [XMLNode.xmlns(tag: 'time', xmlns: entityTimeNamespace)],
          ),
          shouldEncrypt: false,
        ),
      ).timeout(const Duration(seconds: 3));
    } on TimeoutException {
      continue;
    }
    if (result?.attributes['type'] != 'result') continue;
    final offset = parseOffset(
      result
          ?.firstTag('time', xmlns: entityTimeNamespace)
          ?.firstTag('tzo')
          ?.innerText(),
    );
    if (!active()) break;
    if (offset != null) return offset;
  }
  return null;
}
