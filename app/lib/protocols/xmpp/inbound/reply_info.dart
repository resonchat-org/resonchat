// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart' show ReplyData;

/// The XEP-0461 reply metadata carried by one inbound message.
class ReplyInfo {
  const ReplyInfo({required this.targetId, required this.body});

  /// Origin-id of the message being replied to.
  final String targetId;

  /// The quoted text shown above the bubble ([Messages.replyBody]).
  ///
  /// Taken from the fallback range with `> ` markers removed — not the reply
  /// itself. The reply body is [stripFallback] applied to the wire body.
  final String body;

  factory ReplyInfo.from(ReplyData data, String receivedBody) {
    return ReplyInfo(
      targetId: data.id,
      body: quoteFromReply(data, receivedBody),
    );
  }
}

/// Removes the quoted prefix from [receivedBody], if there is one.
String stripFallback(ReplyData data, String receivedBody) {
  final range = data.fallbackRange(receivedBody);
  if (range == null) return receivedBody;
  var rest = receivedBody.replaceRange(range.start, range.end, '');
  // Conversations/monocles separate the quote from the reply with a blank
  // line. The card already provides that gap, so do not store it in the body.
  if (range.start == 0 && range.end > range.start) {
    var first = 0;
    while (first < rest.length && rest.codeUnitAt(first) == 10) {
      first++;
    }
    if (first > 0) rest = rest.substring(first);
  }
  return rest;
}

/// Quoted prose for [ReplyInfo.body] / the reply card (no `> ` markers).
String quoteFromReply(ReplyData data, String receivedBody) {
  final range = data.fallbackRange(receivedBody);
  if (range == null) return '';
  return unquoteFallback(receivedBody.substring(range.start, range.end));
}

/// Strips Conversations-style `> ` line prefixes from a fallback region.
String unquoteFallback(String region) {
  final lines = region.split('\n');
  final out = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    // Trailing empty from a final `\n` on the last quoted line.
    if (i == lines.length - 1 && line.isEmpty) break;
    if (line.startsWith('> ')) {
      out.add(line.substring(2));
    } else if (line == '>') {
      out.add('');
    } else {
      out.add(line);
    }
  }
  return out.join('\n');
}
