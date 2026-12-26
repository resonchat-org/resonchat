// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared nick helpers for group transcripts (highlights, labels, colours).

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';

export 'package:resonchat/protocols/xmpp/muc/occupant_nick.dart';

/// Nick names that count as "us" for bolding highlights in the transcript.
List<String> highlightNicksFor({
  required String mucNick,
  required String chatKey,
}) {
  final names = <String>{};
  if (mucNick.isNotEmpty) names.add(mucNick);
  try {
    final bare = sessionForChat(chatKey).account.userId;
    final at = bare.indexOf('@');
    if (at > 0) names.add(bare.substring(0, at));
  } catch (_) {}
  return names.toList();
}

/// Stable tint for a nick in group transcripts.
Color nickColor(String nick) {
  final hue = (nick.hashCode & 0x7fffffff) % 360;
  return HSLColor.fromAHSL(1, hue.toDouble(), 0.55, 0.42).toColor();
}
