// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Inbound post-quantum messages.
//
// moxxmpp's stanza pipeline knows only OMEMO. Without a handler of this
// kind a PQ message reaches the UI as the literal fallback body with no error
// attached, which is indistinguishable from a successful delivery.
//
// The handler sits *before* the standard handlers and replaces the PQ OMEMO
// ciphertext with the decrypted SCE content (monocles `parseOmemo2Chat`).
// Everything downstream (EME reading, carbon handling, MAM, storage) then
// works exactly as it does for OMEMO.

import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart';

/// What decrypting an inbound PQ stanza produced.
class PqIncomingResult {
  const PqIncomingResult.content(Omemo2SceContent this.content)
    : ignore = false;

  /// Nothing to show and nothing went wrong: a key transport / heartbeat,
  /// an empty envelope, a reflection of our own message or a duplicate.
  const PqIncomingResult.ignore() : content = null, ignore = true;

  final Omemo2SceContent? content;
  final bool ignore;
}

/// Opens a stanza's PQ OMEMO payload. Throws when it cannot be opened.
///
/// [stanzaTimestamp] is the sending time from MAM/delay when known; null for
/// live stanzas (SCE `<time>` then uses receive time).
typedef PqIncomingCallback = Future<PqIncomingResult> Function(
  Stanza stanza,
  DateTime? stanzaTimestamp,
  bool live,
);

/// Why an inbound PQ message could not be opened.
class PqDecryptFailure {
  const PqDecryptFailure(this.stanzaId, this.reason);

  final String? stanzaId;
  final String reason;

  @override
  String toString() => reason;
}

/// Local evidence of opened SCE content, not an outer EME declaration.
class PqDecryptedData implements StanzaHandlerExtension {
  const PqDecryptedData();
}

/// Manager id, so the handler can be found again for diagnostics.
const pqIncomingManagerId = 'resonchat-pq-incoming';

const _nsChatStates = 'http://jabber.org/protocol/chatstates';
const _nsChatMarkers = 'urn:xmpp:chat-markers:0';
const _nsReceipts = 'urn:xmpp:receipts';
const _nsReactions = 'urn:xmpp:reactions:0';
const _nsEphemeral = 'urn:xmpp:ephemeral:0';
const _nsLiveLocation = 'urn:xmpp:live-location:0';
const _nsXhtmlIm = 'http://jabber.org/protocol/xhtml-im';
const _nsFallback = 'urn:xmpp:fallback:0';
const _nsReply = 'urn:xmpp:reply:0';
const _nsStyling = 'urn:xmpp:styling:0';
const _nsSfs = 'urn:xmpp:sfs:0';
const _nsOob = 'jabber:x:oob';

/// monocles `MessageParser.isUnauthenticatedMetadata`.
bool isUnauthenticatedMetadata(String name, String? namespace) {
  if (namespace == null) return false;
  return namespace == _nsChatStates ||
      (name == 'received' &&
          (namespace == _nsReceipts || namespace == _nsChatMarkers)) ||
      (name == 'displayed' && namespace == _nsChatMarkers) ||
      namespace == _nsReactions ||
      namespace == _nsEphemeral ||
      namespace == _nsLiveLocation ||
      (name == 'x' && namespace == 'urn:xmpp:webxdc:0');
}

/// monocles `MessageParser.isOuterContentElement`: content a PQ OMEMO2 sender
/// only ever puts inside the SCE envelope. On the outer stanza it was added
/// on the way and must not be applied to the decrypted message.
bool isOuterContentElement(String name, String? namespace) {
  if (isUnauthenticatedMetadata(name, namespace)) return true;
  final ns = namespace ?? '';
  return switch (name) {
    'html' => ns == _nsXhtmlIm,
    'replace' => ns == 'urn:xmpp:message-correct:0',
    'retract' || 'moderate' || 'moderated' || 'apply-to' =>
      ns.startsWith('urn:xmpp:message-retract:') ||
          ns.startsWith('urn:xmpp:message-moderate:') ||
          ns.startsWith('urn:xmpp:fasten:'),
    'fallback' => ns == _nsFallback,
    'reply' => ns == _nsReply,
    'thread' || 'subject' => ns.isEmpty || ns == 'jabber:client',
    'attention' => ns == 'urn:xmpp:attention:0',
    'unstyled' => ns == _nsStyling,
    'Description' => ns == 'http://www.w3.org/1999/02/22-rdf-syntax-ns#',
    'file-sharing' => ns == _nsSfs,
    'reference' => ns == 'urn:xmpp:reference:0',
    'x' => ns == _nsOob || ns == 'jabber:x:conference',
    'query' => ns == 'http://jabber.org/protocol/disco#items',
    _ => false,
  };
}

/// Decrypts inbound `<encrypted xmlns='urn:monocles:omemo-pq:1'/>` elements.
class PqIncomingManager extends XmppManagerBase {
  PqIncomingManager(this._decrypt, this._onFailure)
    : super(pqIncomingManagerId);

  final PqIncomingCallback _decrypt;
  final void Function(PqDecryptFailure failure) _onFailure;

  @override
  Future<bool> isSupported() async => true;

  @override
  List<StanzaHandler> getIncomingPreStanzaHandlers() => [
    StanzaHandler(
      stanzaTag: 'message',
      tagName: 'encrypted',
      tagXmlns: omemo2Xmlns,
      // Ahead of the OMEMO handler, though the two never collide:
      // both use the tag <encrypted />, separated by namespace.
      priority: pqDecryptPriority,
      callback: _onIncoming,
    ),
  ];

  Future<StanzaHandlerData> _onIncoming(
    Stanza stanza,
    StanzaHandlerData state,
  ) async {
    // Never believe outer content on a PQ message, whatever happens next
    // (monocles `dropUntrustedOuterElements`).
    final kept = state.stanza.children
        .where(
          (c) =>
              !(c.tag == 'encrypted' && c.xmlns == omemo2Xmlns) &&
              !isOuterContentElement(c.tag, c.xmlns),
        )
        .toList();
    // A real content message always carries the fallback <body/>; metadata
    // stanzas never do. Only the former may surface a failure.
    final isContentMessage = stanza.firstTag('body') != null;
    final outerChildren = [
      for (final c in kept)
        if (c.tag != 'body') c,
    ];

    final PqIncomingResult result;
    try {
      // XEP-0203's regular handler has not yet parsed offline deliveries.
      final timestamp = _stanzaTimestamp(state, stanza);
      result = await _decrypt(
        stanza,
        timestamp,
        timestamp == null && stanza.type != 'groupchat',
      );
    } catch (e) {
      // One corrupt or truncated message must not cost the user the whole
      // session: moxxmpp has nowhere to put an exception thrown here.
      state.stanza = state.stanza.copyWith(children: outerChildren);
      if (!isContentMessage) return state;
      final reason = 'post-quantum message could not be opened: $e';
      final failure = PqDecryptFailure(stanza.id, reason);
      state.encryptionError = failure;
      _onFailure(failure);
      return state;
    }

    // An empty <body/> never becomes a bubble; metadata-only envelopes still
    // deliver their chat state / markers / receipts / reactions downstream.
    final content = result.content;
    if (content != null) {
      state.extensions.set(const PqDecryptedData());
      state.authenticated = true;
    }
    final hasBody = content?.body?.isNotEmpty ?? false;
    final injected = <XMLNode>[
      for (final el in content?.elements ?? const [])
        if (el.name.local != 'body' || hasBody)
          XMLNode.fromString(omemo2SerializeElement(el)),
    ];
    state.stanza = state.stanza.copyWith(
      children: <XMLNode>[...injected, ...outerChildren],
    );
    state.encrypted = true;
    return state;
  }
}

/// Prefer MAM / parsed delay extensions; fall back to a raw `<delay/>` child.
DateTime? _stanzaTimestamp(StanzaHandlerData state, Stanza stanza) {
  final mam = state.extensions.get<MAMData>();
  if (mam != null) return mam.delay.timestamp;
  final delayed = state.extensions.get<DelayedDeliveryData>();
  if (delayed != null) return delayed.timestamp;
  final delay = stanza.firstTag('delay', xmlns: delayedDeliveryXmlns);
  final stamp = delay?.attributes['stamp'] as String?;
  if (stamp == null || stamp.isEmpty) return null;
  return DateTime.tryParse(stamp);
}
