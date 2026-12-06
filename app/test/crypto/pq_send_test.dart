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

import 'package:resonchat/crypto/dual/track.dart';
import 'package:resonchat/xmpp/encryption/eme.dart';
import 'package:resonchat/xmpp/encryption/pq_stanza.dart';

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
    test('puts the ciphertext on the wire, not just in memory', () {
      // The regression this whole file is about.
      final nodes = pqSendingCallback(
        TypedMap<StanzaHandlerExtension>.fromList([
          const MessageBodyData('fallback text'),
          _eme,
          PqEncryptedData(_payload()),
        ]),
      );

      final xml = nodes.map((n) => n.toXml()).join();
      expect(xml, contains(pqo.omemo2Xmlns));
      expect(xml, contains(base64Encode(utf8.encode('ciphertext'))));
      // The declaration travels with it: without it a receiver has no way to
      // tell which track the blob belongs to.
      expect(xml, contains(pqo.omemo2EmeName));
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

    test('the sender device id survives serialisation', () {
      // Header/sid is how a receiving device picks the right session; losing
      // it turns every inbound PQ message into "cannot decrypt".
      final nodes = pqSendingCallback(
        TypedMap<StanzaHandlerExtension>.fromList([
          PqEncryptedData(_payload(sid: 4242)),
        ]),
      );
      expect(nodes.first.toXml(), contains("sid='4242'"));
    });
  });

  group('extractPqPayload', () {
    test('reads back what the sending callback wrote', () {
      // Round trip: what goes out must be what comes back, or the two tests
      // above are both describing a format nobody speaks.
      final nodes = pqSendingCallback(
        TypedMap<StanzaHandlerExtension>.fromList([
          _eme,
          PqEncryptedData(_payload(sid: 7)),
        ]),
      );
      final stanza = Stanza.message(children: nodes);
      final parsed = extractPqPayload(stanza);

      expect(parsed, isNotNull);
      expect(parsed!.sid, 7);
      expect(parsed.payload, utf8.encode('ciphertext'));
      expect(parsed.keysByJid['bob@example.org']!.single.rid, 2);
    });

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

  group('classic OMEMO must not wrap PQ', () {
    // monocles: ENCRYPTION_AXOLOTL vs ENCRYPTION_AXOLOTL_OMEMO2 are separate
    // branches. If axolotl wraps a PQ stanza it encrypts the fallback body
    // and the peer only ever decrypts to the fallback text.
    test('a PQ stanza already carries monocles encrypted', () {
      final nodes = pqSendingCallback(
        TypedMap<StanzaHandlerExtension>.fromList([
          _eme,
          PqEncryptedData(_payload()),
        ]),
      );
      final stanza = Stanza.message(
        children: [
          const MessageBodyData(pqo.omemo2FallbackBody).toXML(),
          ...nodes,
        ],
      );
      expect(
        stanza.firstTag('encrypted', xmlns: pqo.omemo2Xmlns),
        isNotNull,
        reason: 'send hook skips classic encrypt when this is present',
      );
      expect(stanza.firstTag('body')?.innerText(), pqo.omemo2FallbackBody);
    });
  });
}
