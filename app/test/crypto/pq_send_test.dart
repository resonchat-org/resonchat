// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Sending the B track.
//
// These tests exist because of a bug that was invisible from the inside: the
// PQ ciphertext was handed to moxxmpp as a stanza extension, and moxxmpp
// silently dropped it because it only serialises the extensions it ships
// with. The message went out in plaintext wearing the fallback body, and
// every log line said the message was encrypted.
//
// So: a test that only checks "we produced a ciphertext" is worth nothing.
// These check what actually reaches the stanza.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:moxxmpp/moxxmpp.dart';
import 'package:omemo_pq/omemo_pq.dart' as pqo;

import 'package:resonchat/protocols/xmpp/encryption/eme.dart';
import 'package:resonchat/protocols/xmpp/encryption/pq_omemo/pq_stanza.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';

pqo.Omemo2EncryptedMessage _payload({int sid = 1}) {
  return pqo.Omemo2EncryptedMessage(
    sid: sid,
    keysByJid: {
      'bob@example.org': [
        pqo.Omemo2Key(rid: 2, data: utf8.encode('wrap'), kex: false),
      ],
    },
    payload: utf8.encode('ciphertext'),
    commit: Uint8List(64)..fillRange(0, 64, 1),
  );
}

const _eme = EmeData(Track.pq, name: pqo.omemo2EmeName);

void main() {
  group('pqSendingCallback', () {
    test('writes the ciphertext, sender id and EME to the stanza', () {
      final nodes = pqSendingCallback(
        TypedMap<StanzaHandlerExtension>.fromList([
          const MessageBodyData('fallback text'),
          _eme,
          PqEncryptedData(_payload(sid: 4242)),
        ]),
      );

      final xml = nodes.map((n) => n.toXml()).join();
      expect(xml, contains(pqo.omemo2Xmlns));
      expect(xml, contains(base64Encode(utf8.encode('ciphertext'))));
      expect(xml, contains(pqo.omemo2EmeName));
      final parsed = extractPqPayload(Stanza.message(children: nodes));
      expect(parsed, isNotNull);
      expect(parsed!.sid, 4242);
      expect(parsed.payload, utf8.encode('ciphertext'));
      expect(parsed.keysByJid['bob@example.org']!.single.rid, 2);
    });

    test('carries the monocles store hint', () {
      final nodes = pqSendingCallback(
        TypedMap<StanzaHandlerExtension>.fromList([
          _eme,
          PqEncryptedData(_payload()),
        ]),
      );
      expect(
        nodes.where(
          (n) => n.tag == 'store' && n.xmlns == messageProcessingHintsXmlns,
        ),
        hasLength(1),
      );
      expect(nodes.first.tag, 'encrypted');
      expect(nodes.last.tag, 'encryption');
    });

    test('leaves a message with no B-track payload alone', () {
      // Otherwise every A-track and plaintext message would grow a stray
      // <encrypted /> element it has no business carrying.
      expect(
        pqSendingCallback(
          TypedMap<StanzaHandlerExtension>.fromList([
            const MessageBodyData('hello'),
            const MessageIdData('m1'),
          ]),
        ),
        isEmpty,
      );
    });
  });

  group('extractPqPayload', () {
    test('an A-track OMEMO message is not mistaken for a B-track one', () {
      // Both tracks use the tag <encrypted />. Getting this wrong would have
      // us feeding standard OMEMO ciphertext to the PQ decryptor, which fails
      // noisily and looks like a key problem rather than a routing one.
      final stanza = Stanza.message(
        children: [
          XMLNode.xmlns(tag: 'encrypted', xmlns: omemoXmlns, children: []),
        ],
      );
      expect(extractPqPayload(stanza), isNull);
    });

    test('a plaintext message yields nothing rather than throwing', () {
      final stanza = Stanza.message(
        children: [const MessageBodyData('just text').toXML()],
      );
      expect(extractPqPayload(stanza), isNull);
    });
  });
}
