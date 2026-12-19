// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Carries a B-track (PQ-OMEMO2) `<encrypted>` element through moxxmpp's
// stanza pipeline.
//
// moxxmpp's own OMEMO manager only knows the A-track namespace, so the
// B track plugs in as an opaque extension.

import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart';
import 'package:xml/xml.dart';

import 'package:resonchat/protocols/xmpp/encryption/eme.dart';

/// Stanza extension holding a B-track encrypted element.
class PqEncryptedData implements StanzaHandlerExtension {
  const PqEncryptedData(this.message);

  final Omemo2EncryptedMessage message;

  XMLNode toXml() => XMLNode.fromString(message.toXml().toXmlString());
}

/// XEP-0334 `<store/>`: monocles puts it on every OMEMO2 message.
XMLNode pqStoreHint() =>
    XMLNode.xmlns(tag: 'store', xmlns: messageProcessingHintsXmlns);

/// Serialises the B track's ciphertext, its store hint and its EME
/// declaration into the outgoing `<message />` (monocles
/// `generateOmemo2Chat`).
///
/// Registered with moxxmpp's MessageManager, which only knows how to
/// serialise the extensions it ships with. Without this the ciphertext is
/// dropped and the stanza leaves in plaintext wearing the fallback body.
///
/// Emits nothing when no B-track payload is attached, so A-track and
/// plaintext messages are untouched.
List<XMLNode> pqSendingCallback(TypedMap<StanzaHandlerExtension> extensions) {
  final payload = extensions.get<PqEncryptedData>();
  if (payload == null) return [];
  final eme = extensions.get<EmeData>();
  return <XMLNode>[payload.toXml(), pqStoreHint(), ?eme?.toXML()];
}

/// Finds and parses the B-track `<encrypted>` element in a stanza's XML.
/// Null when there is none or it does not parse.
Omemo2EncryptedMessage? extractPqPayload(Stanza stanza) {
  for (final child in stanza.children) {
    if (child.tag != 'encrypted') continue;
    if (child.xmlns != omemo2Xmlns) continue;
    try {
      return Omemo2EncryptedMessage.fromXml(
        XmlDocument.parse(child.toXml()).rootElement,
      );
    } catch (_) {
      return null;
    }
  }
  return null;
}
