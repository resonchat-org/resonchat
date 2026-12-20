// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// RFC 6121 `<thread/>` helpers (monocles 「消息串」).
//
// Distinct from XEP-0461 replies: a thread is a topic id inside one chat/MUC,
// not a pointer at a parent message. Optional `parent` forks a sub-thread.

import 'dart:math';

import 'package:moxxmpp/moxxmpp.dart'
    show StanzaHandlerExtension, XMLNode, stanzaXmlns;

import 'package:resonchat/domain/messaging/timeline.dart';

/// Parsed / outbound thread metadata carried on a message.
class ThreadData implements StanzaHandlerExtension {
  const ThreadData({required this.id, this.parent = ''});

  /// Thread id (UUID string on the wire).
  final String id;

  /// Parent thread id when forking, else empty.
  final String parent;

  bool get hasParent => parent.isNotEmpty;
}

/// Builds a RFC 6121 `<thread/>` element.
XMLNode threadNode({required String id, String parent = ''}) {
  return XMLNode(
    tag: 'thread',
    attributes: {'xmlns': stanzaXmlns, if (parent.isNotEmpty) 'parent': parent},
    text: id,
  );
}

/// Reads `<thread/>` from a message stanza (or SCE-injected children).
ThreadData? threadDataFromStanza(XMLNode stanza) {
  final el =
      stanza.firstTag('thread', xmlns: stanzaXmlns) ??
      stanza.firstTag('thread');
  if (el == null) return null;
  final id = el.innerText().trim();
  if (id.isEmpty) return null;
  final parent = (el.attributes['parent'] ?? '').toString().trim();
  return ThreadData(id: id, parent: parent);
}

/// New random thread id (UUID v4 style, no extra package).
String newThreadId() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String h(int b) => b.toRadixString(16).padLeft(2, '0');
  final s = bytes.map(h).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-'
      '${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

/// Monocles `forkNullThread`: in a MUC, if [targetThreadId] is empty, adopt
/// the thread of any message that replies to [targetReplyId].
///
/// Returns the adopted thread id, or null when nothing was found (caller should
/// [newThreadId]).
String? forkNullThreadId({
  required bool isGroup,
  required String targetThreadId,
  required String targetReplyId,
  required Iterable<({String replyTo, String threadId})> messages,
}) {
  if (targetThreadId.isNotEmpty) return targetThreadId;
  if (!isGroup || targetReplyId.isEmpty) return null;
  for (final m in messages) {
    if (m.replyTo == targetReplyId && m.threadId.isNotEmpty) {
      return m.threadId;
    }
  }
  return null;
}

/// A reply reference alone does not put its target in an XMPP thread.
List<ChatMessage> xmppThreadMessages(String id, List<ChatMessage> messages) =>
    messages.where((m) => m.threadId == id).toList();
