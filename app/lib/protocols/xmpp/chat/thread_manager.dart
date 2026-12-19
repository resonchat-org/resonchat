// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Incoming RFC 6121 `<thread/>` → [ThreadData] on the message event.

import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/protocols/xmpp/chat/threads.dart';

const String threadManagerId = 'resonchat.thread';

/// Parses `<thread/>` on inbound messages (before [MessageManager]).
class ThreadManager extends XmppManagerBase {
  ThreadManager() : super(threadManagerId);

  @override
  Future<bool> isSupported() async => true;

  @override
  List<StanzaHandler> getIncomingStanzaHandlers() => [
    StanzaHandler(
      stanzaTag: 'message',
      tagName: 'thread',
      callback: _onMessage,
      priority: messageExtensionPriority,
    ),
  ];

  Future<StanzaHandlerData> _onMessage(
    Stanza stanza,
    StanzaHandlerData state,
  ) async {
    final parsed = threadDataFromStanza(state.stanza);
    if (parsed != null) {
      state.extensions.set(parsed);
    }
    return state;
  }
}

/// MessageManager send callback: emit `<thread/>` when [ThreadData] is set.
List<XMLNode> threadSendingCallback(
  TypedMap<StanzaHandlerExtension> extensions,
) {
  final data = extensions.get<ThreadData>();
  if (data == null || data.id.isEmpty) return const [];
  return [threadNode(id: data.id, parent: data.parent)];
}
