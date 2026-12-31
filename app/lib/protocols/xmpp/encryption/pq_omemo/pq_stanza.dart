// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Carries a PQ OMEMO `<encrypted>` element through moxxmpp's
// stanza pipeline.
//
// moxxmpp's own OMEMO manager only knows the OMEMO namespace, so the
// PQ OMEMO plugs in as an opaque extension.

import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart';
import 'package:xml/xml.dart';

import 'package:resonchat/protocols/xmpp/encryption/eme.dart';

/// Stanza extension holding a PQ OMEMO encrypted element.
class PqEncryptedData implements StanzaHandlerExtension {
  const PqEncryptedData(this.message);

  final Omemo2EncryptedMessage message;

  XMLNode toXml() => XMLNode.fromString(message.toXml().toXmlString());
}

/// XEP-0334 `<store/>`: monocles puts it on every OMEMO2 message.
XMLNode pqStoreHint() => MessageProcessingHint.store.toXML();

/// Converts a stanza extension into the XML element shape the SCE builder
/// accepts. The returned element may still be attached to [node]'s document;
/// callers only pass it to `PqOmemoManager.encrypt`, which copies it into the
/// envelope.
XmlElement pqContentElement(XMLNode node) =>
    XmlDocument.parse(node.toXml()).rootElement;

/// Serialises PQ OMEMO's ciphertext, its store hint and its EME
/// declaration into the outgoing `<message />` (monocles
/// `generateOmemo2Chat`).
///
/// Registered with moxxmpp's MessageManager, which only knows how to
/// serialise the extensions it ships with. Without this the ciphertext is
/// dropped and the stanza leaves in plaintext wearing the fallback body.
///
/// Emits nothing when no PQ OMEMO payload is attached, so OMEMO and
/// plaintext messages are untouched.
List<XMLNode> pqSendingCallback(TypedMap<StanzaHandlerExtension> extensions) {
  final payload = extensions.get<PqEncryptedData>();
  if (payload == null) return [];
  final eme = extensions.get<EmeData>();
  return <XMLNode>[payload.toXml(), pqStoreHint(), ?eme?.toXML()];
}

/// Finds and parses the PQ OMEMO `<encrypted>` element in a stanza's XML.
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
