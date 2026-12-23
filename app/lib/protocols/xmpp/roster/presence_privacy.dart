// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:moxxmpp/moxxmpp.dart';

Stanza withoutPresenceDetails(Stanza stanza) => stanza.copyWith(
  children: [
    for (final node in stanza.children)
      if (!{'show', 'status', 'idle'}.contains(node.tag)) node,
  ],
);

class PresencePrivacyManager extends XmppManagerBase {
  PresencePrivacyManager(this.shareTime, this.shareStatus, this.known)
    : super('resonchat.presencePrivacy');
  final bool Function() shareTime, shareStatus;
  final Future<bool> Function(String) known;
  Future<bool> _mayAnswer(String? jid) async {
    final bare = jid?.split('/').first;
    return bare != null &&
        bare.isNotEmpty &&
        shareTime() &&
        await known(bare) &&
        shareTime();
  }

  @override
  Future<bool> isSupported() async => true;
  @override
  List<String> getDiscoFeatures() => [if (shareTime()) entityTimeNamespace];
  @override
  List<StanzaHandler> getOutgoingPreStanzaHandlers() => [
    StanzaHandler(
      stanzaTag: 'iq',
      tagName: 'time',
      tagXmlns: entityTimeNamespace,
      callback: (stanza, state) async {
        // A response may have waited in the outbound queue during a toggle.
        if (stanza.type == 'result' && !await _mayAnswer(stanza.to)) {
          state.cancel = true;
        }
        return state;
      },
    ),
    StanzaHandler(
      stanzaTag: 'presence',
      callback: (stanza, state) async {
        if (!shareStatus() &&
            ((stanza.type ?? '').isEmpty ||
                stanza.type == 'available' ||
                stanza.type == 'unavailable')) {
          state.stanza = withoutPresenceDetails(state.stanza);
        }
        return state;
      },
    ),
  ];
  @override
  List<StanzaHandler> getIncomingStanzaHandlers() => [
    StanzaHandler(
      stanzaTag: 'iq',
      tagName: 'time',
      tagXmlns: entityTimeNamespace,
      callback: _answer,
    ),
  ];
  Future<StanzaHandlerData> _answer(
    Stanza stanza,
    StanzaHandlerData state,
  ) async {
    if (stanza.type != 'get') return state;
    if (!await _mayAnswer(stanza.from)) {
      await reply(state, 'error', [
        buildErrorElement('cancel', 'service-unavailable'),
      ]);
    } else {
      await reply(state, 'result', [entityTimePayload(DateTime.now())]);
    }
    return state..done = true;
  }
}
