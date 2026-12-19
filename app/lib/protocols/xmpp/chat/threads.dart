// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// RFC 6121 `<thread/>` helpers (monocles 「消息串」).
//
// Distinct from XEP-0461 replies: a thread is a topic id inside one chat/MUC,
// not a pointer at a parent message. Optional `parent` forks a sub-thread.

import 'package:moxxmpp/moxxmpp.dart'
    show StanzaHandlerExtension, XMLNode, stanzaXmlns;

export 'package:resonchat/domain/messaging/threads.dart';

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
